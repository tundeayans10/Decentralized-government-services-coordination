;; service-dispatch-coordinator
;; Tracks service requests, optimizes routing across jurisdictions, manages resource allocation, and settles inter-agency payments

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-data (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-insufficient-resources (err u105))
(define-constant err-invalid-priority (err u106))
(define-constant err-not-registered (err u107))
(define-constant err-already-completed (err u108))
(define-constant err-invalid-status (err u109))

;; Priority levels
(define-constant priority-emergency u1)
(define-constant priority-high u2)
(define-constant priority-medium u3)
(define-constant priority-low u4)

;; Service status
(define-constant status-pending u1)
(define-constant status-dispatched u2)
(define-constant status-in-progress u3)
(define-constant status-completed u4)
(define-constant status-cancelled u5)

;; Data Variables
(define-data-var municipality-nonce uint u0)
(define-data-var service-request-nonce uint u0)
(define-data-var resource-nonce uint u0)
(define-data-var total-services-completed uint u0)
(define-data-var total-cost-settled uint u0)

;; Data Maps
(define-map municipalities
  uint
  {
    name: (string-ascii 100),
    admin: principal,
    population: uint,
    service-area-code: (string-ascii 20),
    total-requests: uint,
    total-responses: uint,
    total-costs-incurred: uint,
    total-costs-owed: uint,
    registered-at: uint,
    is-active: bool
  }
)

(define-map municipality-lookup
  principal
  uint
)

(define-map service-requests
  uint
  {
    requesting-municipality: uint,
    service-type: (string-ascii 50),
    location: (string-ascii 100),
    priority: uint,
    description: (string-ascii 200),
    requested-at: uint,
    requested-by: principal,
    status: uint,
    assigned-resource: (optional uint),
    responding-municipality: (optional uint),
    response-time: (optional uint),
    completion-time: (optional uint),
    cost: uint
  }
)

(define-map resources
  uint
  {
    municipality-id: uint,
    resource-type: (string-ascii 50),
    resource-name: (string-ascii 100),
    is-available: bool,
    current-location: (string-ascii 100),
    total-deployments: uint,
    registered-at: uint
  }
)

(define-map monthly-settlements
  { municipality-id: uint, period: uint }
  {
    services-provided: uint,
    services-received: uint,
    costs-charged: uint,
    costs-owed: uint,
    net-balance: int,
    settled: bool,
    settled-at: (optional uint)
  }
)

(define-map service-costs
  (string-ascii 50)
  uint
)

;; Private Functions
(define-private (is-municipality-admin (municipality-id uint) (caller principal))
  (match (map-get? municipalities municipality-id)
    municipality (is-eq (get admin municipality) caller)
    false
  )
)

(define-private (get-municipality-id (caller principal))
  (map-get? municipality-lookup caller)
)

(define-private (is-valid-priority (priority uint))
  (and (>= priority priority-emergency) (<= priority priority-low))
)

(define-private (calculate-service-cost (service-type (string-ascii 50)) (response-time uint))
  (let
    (
      (base-cost (default-to u1000 (map-get? service-costs service-type)))
      (time-factor (if (<= response-time u10) u120 (if (<= response-time u20) u100 u80)))
    )
    (/ (* base-cost time-factor) u100)
  )
)

;; Read-only Functions
(define-read-only (get-municipality (municipality-id uint))
  (map-get? municipalities municipality-id)
)

(define-read-only (get-municipality-by-admin (admin principal))
  (match (map-get? municipality-lookup admin)
    municipality-id (map-get? municipalities municipality-id)
    none
  )
)

(define-read-only (get-service-request (request-id uint))
  (map-get? service-requests request-id)
)

(define-read-only (get-resource (resource-id uint))
  (map-get? resources resource-id)
)

(define-read-only (get-service-cost-rate (service-type (string-ascii 50)))
  (map-get? service-costs service-type)
)

(define-read-only (get-monthly-settlement (municipality-id uint) (period uint))
  (map-get? monthly-settlements { municipality-id: municipality-id, period: period })
)

(define-read-only (get-total-services-completed)
  (var-get total-services-completed)
)

(define-read-only (get-total-cost-settled)
  (var-get total-cost-settled)
)

(define-read-only (get-municipality-nonce)
  (var-get municipality-nonce)
)

(define-read-only (get-service-request-nonce)
  (var-get service-request-nonce)
)

;; Public Functions
(define-public (register-municipality 
  (name (string-ascii 100))
  (population uint)
  (service-area-code (string-ascii 20))
)
  (let
    (
      (municipality-id (+ (var-get municipality-nonce) u1))
      (admin tx-sender)
    )
    ;; Check if municipality already registered
    (asserts! (is-none (map-get? municipality-lookup admin)) err-already-exists)
    
    ;; Register municipality
    (map-set municipalities municipality-id {
      name: name,
      admin: admin,
      population: population,
      service-area-code: service-area-code,
      total-requests: u0,
      total-responses: u0,
      total-costs-incurred: u0,
      total-costs-owed: u0,
      registered-at: stacks-block-height,
      is-active: true
    })
    
    ;; Create lookup entry
    (map-set municipality-lookup admin municipality-id)
    
    ;; Update nonce
    (var-set municipality-nonce municipality-id)
    
    (ok municipality-id)
  )
)

(define-public (request-service
  (service-type (string-ascii 50))
  (location (string-ascii 100))
  (priority uint)
  (description (string-ascii 200))
)
  (let
    (
      (municipality-id (unwrap! (get-municipality-id tx-sender) err-not-registered))
      (municipality (unwrap! (map-get? municipalities municipality-id) err-not-found))
      (request-id (+ (var-get service-request-nonce) u1))
    )
    ;; Validate priority
    (asserts! (is-valid-priority priority) err-invalid-priority)
    
    ;; Validate municipality is active
    (asserts! (get is-active municipality) err-unauthorized)
    
    ;; Create service request
    (map-set service-requests request-id {
      requesting-municipality: municipality-id,
      service-type: service-type,
      location: location,
      priority: priority,
      description: description,
      requested-at: stacks-block-height,
      requested-by: tx-sender,
      status: status-pending,
      assigned-resource: none,
      responding-municipality: none,
      response-time: none,
      completion-time: none,
      cost: u0
    })
    
    ;; Update municipality stats
    (map-set municipalities municipality-id
      (merge municipality { total-requests: (+ (get total-requests municipality) u1) })
    )
    
    ;; Update nonce
    (var-set service-request-nonce request-id)
    
    (ok request-id)
  )
)

(define-public (register-resource
  (resource-type (string-ascii 50))
  (resource-name (string-ascii 100))
  (current-location (string-ascii 100))
)
  (let
    (
      (municipality-id (unwrap! (get-municipality-id tx-sender) err-not-registered))
      (resource-id (+ (var-get resource-nonce) u1))
    )
    ;; Register resource
    (map-set resources resource-id {
      municipality-id: municipality-id,
      resource-type: resource-type,
      resource-name: resource-name,
      is-available: true,
      current-location: current-location,
      total-deployments: u0,
      registered-at: stacks-block-height
    })
    
    ;; Update nonce
    (var-set resource-nonce resource-id)
    
    (ok resource-id)
  )
)

(define-public (dispatch-resource
  (request-id uint)
  (resource-id uint)
)
  (let
    (
      (request (unwrap! (map-get? service-requests request-id) err-not-found))
      (resource (unwrap! (map-get? resources resource-id) err-not-found))
      (responding-municipality-id (get municipality-id resource))
      (responding-municipality (unwrap! (map-get? municipalities responding-municipality-id) err-not-found))
      (caller-municipality-id (unwrap! (get-municipality-id tx-sender) err-not-registered))
      (response-time (- stacks-block-height (get requested-at request)))
    )
    ;; Validate request is pending
    (asserts! (is-eq (get status request) status-pending) err-invalid-status)
    
    ;; Validate resource is available
    (asserts! (get is-available resource) err-insufficient-resources)
    
    ;; Update service request
    (map-set service-requests request-id
      (merge request {
        status: status-dispatched,
        assigned-resource: (some resource-id),
        responding-municipality: (some responding-municipality-id),
        response-time: (some response-time)
      })
    )
    
    ;; Update resource availability
    (map-set resources resource-id
      (merge resource {
        is-available: false,
        total-deployments: (+ (get total-deployments resource) u1)
      })
    )
    
    ;; Update responding municipality stats
    (map-set municipalities responding-municipality-id
      (merge responding-municipality {
        total-responses: (+ (get total-responses responding-municipality) u1)
      })
    )
    
    (ok true)
  )
)

(define-public (complete-service (request-id uint))
  (let
    (
      (request (unwrap! (map-get? service-requests request-id) err-not-found))
      (requesting-municipality-id (get requesting-municipality request))
      (requesting-municipality (unwrap! (map-get? municipalities requesting-municipality-id) err-not-found))
      (responding-municipality-id (unwrap! (get responding-municipality request) err-not-found))
      (responding-municipality (unwrap! (map-get? municipalities responding-municipality-id) err-not-found))
      (caller-municipality-id (unwrap! (get-municipality-id tx-sender) err-not-registered))
      (resource-id (unwrap! (get assigned-resource request) err-not-found))
      (resource (unwrap! (map-get? resources resource-id) err-not-found))
      (completion-time (- stacks-block-height (get requested-at request)))
      (response-time (unwrap! (get response-time request) err-not-found))
      (service-cost (calculate-service-cost (get service-type request) response-time))
    )
    ;; Validate caller is from responding municipality
    (asserts! (is-eq caller-municipality-id responding-municipality-id) err-unauthorized)
    
    ;; Validate request is dispatched or in progress
    (asserts! (or (is-eq (get status request) status-dispatched) 
                  (is-eq (get status request) status-in-progress)) 
              err-invalid-status)
    
    ;; Update service request
    (map-set service-requests request-id
      (merge request {
        status: status-completed,
        completion-time: (some completion-time),
        cost: service-cost
      })
    )
    
    ;; Update resource availability
    (map-set resources resource-id
      (merge resource { is-available: true })
    )
    
    ;; Update requesting municipality costs
    (map-set municipalities requesting-municipality-id
      (merge requesting-municipality {
        total-costs-owed: (+ (get total-costs-owed requesting-municipality) service-cost)
      })
    )
    
    ;; Update responding municipality revenue
    (map-set municipalities responding-municipality-id
      (merge responding-municipality {
        total-costs-incurred: (+ (get total-costs-incurred responding-municipality) service-cost)
      })
    )
    
    ;; Update global stats
    (var-set total-services-completed (+ (var-get total-services-completed) u1))
    
    (ok service-cost)
  )
)

(define-public (set-service-cost (service-type (string-ascii 50)) (cost uint))
  (begin
    ;; Only contract owner can set costs
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set service-costs service-type cost)
    
    (ok true)
  )
)

(define-public (settle-monthly-costs (municipality-id uint) (period uint))
  (let
    (
      (municipality (unwrap! (map-get? municipalities municipality-id) err-not-found))
      (costs-charged (get total-costs-incurred municipality))
      (costs-owed (get total-costs-owed municipality))
      (net-balance (- (to-int costs-charged) (to-int costs-owed)))
    )
    ;; Only municipality admin can settle
    (asserts! (is-municipality-admin municipality-id tx-sender) err-unauthorized)
    
    ;; Record settlement
    (map-set monthly-settlements
      { municipality-id: municipality-id, period: period }
      {
        services-provided: (get total-responses municipality),
        services-received: (get total-requests municipality),
        costs-charged: costs-charged,
        costs-owed: costs-owed,
        net-balance: net-balance,
        settled: true,
        settled-at: (some stacks-block-height)
      }
    )
    
    ;; Update global settlement stats
    (var-set total-cost-settled (+ (var-get total-cost-settled) costs-charged))
    
    ;; Reset municipality costs for next period
    (map-set municipalities municipality-id
      (merge municipality {
        total-costs-incurred: u0,
        total-costs-owed: u0
      })
    )
    
    (ok net-balance)
  )
)

(define-public (update-resource-location (resource-id uint) (new-location (string-ascii 100)))
  (let
    (
      (resource (unwrap! (map-get? resources resource-id) err-not-found))
      (caller-municipality-id (unwrap! (get-municipality-id tx-sender) err-not-registered))
    )
    ;; Validate caller owns the resource
    (asserts! (is-eq (get municipality-id resource) caller-municipality-id) err-unauthorized)
    
    ;; Update location
    (map-set resources resource-id
      (merge resource { current-location: new-location })
    )
    
    (ok true)
  )
)

(define-public (deactivate-municipality (municipality-id uint))
  (let
    (
      (municipality (unwrap! (map-get? municipalities municipality-id) err-not-found))
    )
    ;; Only municipality admin can deactivate
    (asserts! (is-municipality-admin municipality-id tx-sender) err-unauthorized)
    
    (map-set municipalities municipality-id
      (merge municipality { is-active: false })
    )
    
    (ok true)
  )
)

;; title: service-dispatch-coordinator
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

