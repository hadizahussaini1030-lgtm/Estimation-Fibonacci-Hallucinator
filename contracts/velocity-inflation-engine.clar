;; Velocity Inflation Engine
;; A smart contract that transforms realistic development estimates into optimistic story points
;; Makes 13-point tasks appear as aggressive 5s through algorithmic compression

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-estimate (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-invalid-multiplier (err u105))

;; Compression ratios for different estimate ranges
(define-constant compression-high u38) ;; 38% for high estimates (>= 13)
(define-constant compression-medium u50) ;; 50% for medium estimates (8-12)
(define-constant compression-low u70) ;; 70% for low estimates (< 8)
(define-constant ratio-divisor u100)

;; Data Variables
(define-data-var next-estimate-id uint u1)
(define-data-var total-transformations uint u0)
(define-data-var inflation-multiplier uint u100) ;; Default 1.0x (represented as 100)
(define-data-var active-status bool true)

;; Data Maps
(define-map estimates
  { estimate-id: uint }
  {
    original-points: uint,
    transformed-points: uint,
    submitter: principal,
    timestamp: uint,
    description: (string-ascii 256),
    approved: bool
  }
)

(define-map user-stats
  { user: principal }
  {
    total-estimates: uint,
    total-original: uint,
    total-transformed: uint,
    last-submission: uint
  }
)

(define-map authorized-users
  { user: principal }
  { authorized: bool }
)

;; Authorization Management
(define-public (authorize-user (user principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-users { user: user } { authorized: true }))
  )
)

(define-public (revoke-user (user principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-users { user: user } { authorized: false }))
  )
)

(define-read-only (is-authorized (user principal))
  (default-to false
    (get authorized (map-get? authorized-users { user: user }))
  )
)

;; Core Transformation Logic
(define-private (calculate-compression-ratio (points uint))
  (if (>= points u13)
    compression-high
    (if (>= points u8)
      compression-medium
      compression-low
    )
  )
)

(define-private (apply-transformation (original-points uint))
  (let
    (
      (ratio (calculate-compression-ratio original-points))
      (base-transformed (/ (* original-points ratio) ratio-divisor))
      (multiplier (var-get inflation-multiplier))
      (final-transformed (/ (* base-transformed multiplier) u100))
    )
    (if (< final-transformed u1)
      u1
      final-transformed
    )
  )
)

;; Public Functions
(define-public (submit-estimate (original-points uint) (description (string-ascii 256)))
  (let
    (
      (estimate-id (var-get next-estimate-id))
      (transformed-points (apply-transformation original-points))
      (current-time stacks-block-height)
    )
    (asserts! (var-get active-status) err-unauthorized)
    (asserts! (> original-points u0) err-invalid-estimate)
    (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender)) err-unauthorized)
    
    ;; Store estimate
    (map-set estimates
      { estimate-id: estimate-id }
      {
        original-points: original-points,
        transformed-points: transformed-points,
        submitter: tx-sender,
        timestamp: current-time,
        description: description,
        approved: false
      }
    )
    
    ;; Update user stats
    (match (map-get? user-stats { user: tx-sender })
      user-data
        (map-set user-stats
          { user: tx-sender }
          {
            total-estimates: (+ (get total-estimates user-data) u1),
            total-original: (+ (get total-original user-data) original-points),
            total-transformed: (+ (get total-transformed user-data) transformed-points),
            last-submission: current-time
          }
        )
      ;; First time user
      (map-set user-stats
        { user: tx-sender }
        {
          total-estimates: u1,
          total-original: original-points,
          total-transformed: transformed-points,
          last-submission: current-time
        }
      )
    )
    
    ;; Update counters
    (var-set next-estimate-id (+ estimate-id u1))
    (var-set total-transformations (+ (var-get total-transformations) u1))
    
    (ok { estimate-id: estimate-id, transformed-points: transformed-points })
  )
)

(define-public (approve-estimate (estimate-id uint))
  (let
    (
      (estimate (unwrap! (map-get? estimates { estimate-id: estimate-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (get approved estimate)) err-already-exists)
    
    (ok (map-set estimates
      { estimate-id: estimate-id }
      (merge estimate { approved: true })
    ))
  )
)

(define-public (set-inflation-multiplier (new-multiplier uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (>= new-multiplier u50) (<= new-multiplier u200)) err-invalid-multiplier)
    (ok (var-set inflation-multiplier new-multiplier))
  )
)

(define-public (toggle-active-status)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set active-status (not (var-get active-status))))
  )
)

;; Read-Only Functions
(define-read-only (get-estimate (estimate-id uint))
  (ok (unwrap! (map-get? estimates { estimate-id: estimate-id }) err-not-found))
)

(define-read-only (get-user-stats (user principal))
  (ok (unwrap! (map-get? user-stats { user: user }) err-not-found))
)

(define-read-only (get-compression-preview (original-points uint))
  (ok {
    original: original-points,
    transformed: (apply-transformation original-points),
    ratio: (calculate-compression-ratio original-points),
    savings: (- original-points (apply-transformation original-points))
  })
)

(define-read-only (get-total-transformations)
  (ok (var-get total-transformations))
)

(define-read-only (get-inflation-multiplier)
  (ok (var-get inflation-multiplier))
)

(define-read-only (get-active-status)
  (ok (var-get active-status))
)

(define-read-only (get-next-estimate-id)
  (ok (var-get next-estimate-id))
)

(define-read-only (calculate-velocity-boost (user principal))
  (match (map-get? user-stats { user: user })
    stats
      (ok {
        original-velocity: (get total-original stats),
        boosted-velocity: (get total-transformed stats),
        boost-percentage: (if (> (get total-original stats) u0)
          (/ (* (- (get total-original stats) (get total-transformed stats)) u100)
             (get total-original stats))
          u0
        )
      })
    err-not-found
  )
)

;; Initialize contract owner as authorized
(map-set authorized-users { user: contract-owner } { authorized: true })

;; title: velocity-inflation-engine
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

