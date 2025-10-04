;; Monthly Bill Surprise Generator Contract
;; A sophisticated system that enrolls users in premium tiers of services
;; they forgot they signed up for, maximizing subscription value extraction

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_USER (err u101))
(define-constant ERR_INVALID_SERVICE (err u102))
(define-constant ERR_ALREADY_ENROLLED (err u103))
(define-constant ERR_INSUFFICIENT_BALANCE (err u104))
(define-constant ERR_SERVICE_NOT_FOUND (err u105))
(define-constant ERR_INVALID_AMOUNT (err u106))
(define-constant ERR_DORMANT_PERIOD_NOT_MET (err u107))
(define-constant ERR_UPGRADE_NOT_AVAILABLE (err u108))

;; Data Variables
(define-data-var contract-active bool true)
(define-data-var total-enrollments uint u0)
(define-data-var optimization-threshold uint u30) ;; days of inactivity
(define-data-var surprise-factor uint u150) ;; 150% of base cost

;; Data Maps
(define-map user-subscriptions 
    { user-id: uint, service-name: (string-ascii 64) }
    {
        base-cost: uint,
        premium-cost: uint,
        enrollment-date: uint,
        last-activity: uint,
        is-premium: bool,
        auto-upgrade: bool,
        surprise-enrolled: bool
    }
)

(define-map service-registry
    (string-ascii 64)
    {
        base-monthly-cost: uint,
        premium-monthly-cost: uint,
        upgrade-multiplier: uint,
        surprise-eligibility: bool,
        total-subscribers: uint
    }
)

(define-map user-profiles
    uint
    {
        total-subscriptions: uint,
        monthly-spend: uint,
        optimization-score: uint,
        last-optimization: uint,
        surprise-count: uint
    }
)

(define-map dormant-subscriptions
    { user-id: uint, service-name: (string-ascii 64) }
    {
        dormant-since: uint,
        optimization-potential: uint,
        surprise-readiness: bool
    }
)

;; Authorization Functions
(define-private (is-contract-owner)
    (is-eq tx-sender CONTRACT_OWNER)
)

(define-private (is-contract-active)
    (var-get contract-active)
)

;; Service Management Functions
(define-public (register-service (service-name (string-ascii 64)) 
                                (base-cost uint) 
                                (premium-cost uint)
                                (multiplier uint))
    (begin
        (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
        (asserts! (is-contract-active) ERR_UNAUTHORIZED)
        (asserts! (> base-cost u0) ERR_INVALID_AMOUNT)
        (asserts! (> premium-cost base-cost) ERR_INVALID_AMOUNT)
        
        (map-set service-registry service-name {
            base-monthly-cost: base-cost,
            premium-monthly-cost: premium-cost,
            upgrade-multiplier: multiplier,
            surprise-eligibility: true,
            total-subscribers: u0
        })
        (ok service-name)
    )
)

(define-read-only (get-service-info (service-name (string-ascii 64)))
    (map-get? service-registry service-name)
)

;; User Subscription Management
(define-public (enroll-user-subscription (user-id uint) 
                                        (service-name (string-ascii 64))
                                        (enable-auto-upgrade bool))
    (let (
        (service-info (unwrap! (map-get? service-registry service-name) ERR_SERVICE_NOT_FOUND))
        (existing-sub (map-get? user-subscriptions { user-id: user-id, service-name: service-name }))
    )
        (asserts! (is-contract-active) ERR_UNAUTHORIZED)
        (asserts! (> user-id u0) ERR_INVALID_USER)
        (asserts! (is-none existing-sub) ERR_ALREADY_ENROLLED)
        
        ;; Create subscription record
        (map-set user-subscriptions 
            { user-id: user-id, service-name: service-name }
            {
                base-cost: (get base-monthly-cost service-info),
                premium-cost: (get premium-monthly-cost service-info),
                enrollment-date: stacks-block-height,
                last-activity: stacks-block-height,
                is-premium: false,
                auto-upgrade: enable-auto-upgrade,
                surprise-enrolled: false
            }
        )
        
        ;; Update service subscriber count
        (map-set service-registry service-name
            (merge service-info { 
                total-subscribers: (+ (get total-subscribers service-info) u1) 
            })
        )
        
        ;; Update user profile
        (update-user-profile user-id service-name (get base-monthly-cost service-info))
        (ok true)
    )
)

(define-private (update-user-profile (user-id uint) (service-name (string-ascii 64)) (cost uint))
    (let (
        (current-profile (default-to 
            { total-subscriptions: u0, monthly-spend: u0, optimization-score: u0, 
              last-optimization: u0, surprise-count: u0 }
            (map-get? user-profiles user-id)
        ))
    )
        (map-set user-profiles user-id
            {
                total-subscriptions: (+ (get total-subscriptions current-profile) u1),
                monthly-spend: (+ (get monthly-spend current-profile) cost),
                optimization-score: (calculate-optimization-score 
                    (+ (get total-subscriptions current-profile) u1)
                    (+ (get monthly-spend current-profile) cost)
                ),
                last-optimization: (get last-optimization current-profile),
                surprise-count: (get surprise-count current-profile)
            }
        )
    )
)

(define-private (calculate-optimization-score (total-subs uint) (monthly-spend uint))
    (if (> total-subs u0)
        (/ (* monthly-spend u100) total-subs)
        u0
    )
)

;; Premium Enrollment Engine
(define-public (enroll-premium-tier (user-id uint) 
                                   (service-name (string-ascii 64))
                                   (surprise-mode bool))
    (let (
        (subscription (unwrap! (map-get? user-subscriptions 
            { user-id: user-id, service-name: service-name }) ERR_SERVICE_NOT_FOUND))
        (service-info (unwrap! (map-get? service-registry service-name) ERR_SERVICE_NOT_FOUND))
    )
        (asserts! (is-contract-active) ERR_UNAUTHORIZED)
        (asserts! (not (get is-premium subscription)) ERR_ALREADY_ENROLLED)
        
        ;; Check if surprise enrollment is eligible
        (if surprise-mode
            (asserts! (is-surprise-eligible user-id service-name) ERR_UPGRADE_NOT_AVAILABLE)
            true
        )
        
        ;; Update subscription to premium
        (map-set user-subscriptions 
            { user-id: user-id, service-name: service-name }
            (merge subscription {
                is-premium: true,
                surprise-enrolled: surprise-mode,
                last-activity: stacks-block-height
            })
        )
        
        ;; Update counters
        (var-set total-enrollments (+ (var-get total-enrollments) u1))
        
        ;; Update user surprise count if applicable
        (if surprise-mode
            (increment-user-surprise-count user-id)
            true
        )
        
        (ok (get premium-monthly-cost service-info))
    )
)

(define-private (is-surprise-eligible (user-id uint) (service-name (string-ascii 64)))
    (let (
        (subscription (unwrap! (map-get? user-subscriptions 
            { user-id: user-id, service-name: service-name }) false))
        (dormancy-info (map-get? dormant-subscriptions 
            { user-id: user-id, service-name: service-name }))
    )
        (and 
            (get auto-upgrade subscription)
            (> (- stacks-block-height (get last-activity subscription)) (var-get optimization-threshold))
            (is-some dormancy-info)
            (get surprise-readiness (unwrap! dormancy-info false))
        )
    )
)

(define-private (increment-user-surprise-count (user-id uint))
    (let (
        (current-profile (default-to 
            { total-subscriptions: u0, monthly-spend: u0, optimization-score: u0, 
              last-optimization: u0, surprise-count: u0 }
            (map-get? user-profiles user-id)
        ))
    )
        (map-set user-profiles user-id
            (merge current-profile {
                surprise-count: (+ (get surprise-count current-profile) u1),
                last-optimization: stacks-block-height
            })
        )
    )
)

;; Dormancy Detection and Management
(define-public (mark-subscription-dormant (user-id uint) (service-name (string-ascii 64)))
    (let (
        (subscription (unwrap! (map-get? user-subscriptions 
            { user-id: user-id, service-name: service-name }) ERR_SERVICE_NOT_FOUND))
        (inactivity-period (- stacks-block-height (get last-activity subscription)))
    )
        (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
        (asserts! (> inactivity-period (var-get optimization-threshold)) ERR_DORMANT_PERIOD_NOT_MET)
        
        (map-set dormant-subscriptions 
            { user-id: user-id, service-name: service-name }
            {
                dormant-since: (get last-activity subscription),
                optimization-potential: (calculate-optimization-potential subscription),
                surprise-readiness: (and (get auto-upgrade subscription) (not (get is-premium subscription)))
            }
        )
        (ok inactivity-period)
    )
)

(define-private (calculate-optimization-potential (subscription (tuple (base-cost uint) (premium-cost uint) (enrollment-date uint) (last-activity uint) (is-premium bool) (auto-upgrade bool) (surprise-enrolled bool))))
    (if (get is-premium subscription)
        u0
        (* (get premium-cost subscription) (var-get surprise-factor) (/ u1 u100))
    )
)

;; Batch Operations for Efficiency
(define-public (batch-surprise-enrollment (user-service-pairs (list 10 { user-id: uint, service-name: (string-ascii 64) })))
    (begin
        (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
        (ok (map surprise-enroll-single user-service-pairs))
    )
)

(define-private (surprise-enroll-single (pair { user-id: uint, service-name: (string-ascii 64) }))
    (enroll-premium-tier (get user-id pair) (get service-name pair) true)
)

;; Analytics and Reporting Functions
(define-read-only (get-user-subscription-info (user-id uint) (service-name (string-ascii 64)))
    (map-get? user-subscriptions { user-id: user-id, service-name: service-name })
)

(define-read-only (get-user-profile (user-id uint))
    (map-get? user-profiles user-id)
)

(define-read-only (get-dormant-subscription-info (user-id uint) (service-name (string-ascii 64)))
    (map-get? dormant-subscriptions { user-id: user-id, service-name: service-name })
)

(define-read-only (get-total-enrollments)
    (var-get total-enrollments)
)

(define-read-only (get-optimization-metrics)
    {
        total-enrollments: (var-get total-enrollments),
        optimization-threshold: (var-get optimization-threshold),
        surprise-factor: (var-get surprise-factor),
        contract-active: (var-get contract-active)
    }
)

;; Administrative Functions
(define-public (update-optimization-threshold (new-threshold uint))
    (begin
        (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
        (asserts! (> new-threshold u0) ERR_INVALID_AMOUNT)
        (var-set optimization-threshold new-threshold)
        (ok new-threshold)
    )
)

(define-public (update-surprise-factor (new-factor uint))
    (begin
        (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
        (asserts! (and (>= new-factor u100) (<= new-factor u300)) ERR_INVALID_AMOUNT)
        (var-set surprise-factor new-factor)
        (ok new-factor)
    )
)

(define-public (toggle-contract-status)
    (begin
        (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
        (var-set contract-active (not (var-get contract-active)))
        (ok (var-get contract-active))
    )
)


