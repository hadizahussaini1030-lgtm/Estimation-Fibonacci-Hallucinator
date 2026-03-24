;; Retrospective Amnesia
;; A smart contract that manages historical estimation data with selective memory features
;; Erases memory of previous estimation failures to maintain team morale

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-invalid-threshold (err u202))
(define-constant err-unauthorized (err u203))
(define-constant err-already-purged (err u204))
(define-constant err-invalid-retention (err u205))

;; Default retention periods (in blocks)
(define-constant default-retention-period u4320) ;; ~30 days
(define-constant minimum-retention u144) ;; ~1 day
(define-constant maximum-retention u52560) ;; ~1 year

;; Data Variables
(define-data-var next-record-id uint u1)
(define-data-var total-records uint u0)
(define-data-var total-purged uint u0)
(define-data-var amnesia-threshold uint u20) ;; Percentage variance threshold
(define-data-var retention-period uint default-retention-period)
(define-data-var auto-purge-enabled bool false)
(define-data-var last-purge-block uint u0)

;; Data Maps
(define-map estimation-records
  { record-id: uint }
  {
    estimated-points: uint,
    actual-points: uint,
    variance-percentage: uint,
    submitter: principal,
    timestamp: uint,
    project-name: (string-ascii 128),
    purged: bool,
    retain-forever: bool
  }
)

(define-map user-amnesia-stats
  { user: principal }
  {
    total-records: uint,
    purged-records: uint,
    avg-variance: uint,
    last-record-time: uint,
    amnesia-score: uint
  }
)

(define-map purge-history
  { purge-id: uint }
  {
    records-purged: uint,
    purge-timestamp: uint,
    purged-by: principal,
    threshold-used: uint
  }
)

(define-map privileged-users
  { user: principal }
  { can-purge: bool }
)

;; Privilege Management
(define-public (grant-purge-privilege (user principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set privileged-users { user: user } { can-purge: true }))
  )
)

(define-public (revoke-purge-privilege (user principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set privileged-users { user: user } { can-purge: false }))
  )
)

(define-read-only (can-purge (user principal))
  (default-to false
    (get can-purge (map-get? privileged-users { user: user }))
  )
)

;; Helper Functions
(define-private (calculate-variance (estimated uint) (actual uint))
  (if (is-eq estimated u0)
    u0
    (if (> actual estimated)
      (/ (* (- actual estimated) u100) estimated)
      (/ (* (- estimated actual) u100) estimated)
    )
  )
)

(define-private (should-purge (variance uint) (timestamp uint))
  (let
    (
      (threshold (var-get amnesia-threshold))
      (retention (var-get retention-period))
      (age (- stacks-block-height timestamp))
    )
    (and
      (> variance threshold)
      (> age retention)
    )
  )
)

(define-private (calculate-amnesia-score (total-recs uint) (purged-recs uint) (avg-var uint))
  (if (is-eq total-recs u0)
    u0
    (let
      (
        (purge-ratio (/ (* purged-recs u100) total-recs))
        (variance-factor (if (> avg-var u50) u50 avg-var))
      )
      (/ (+ purge-ratio variance-factor) u2)
    )
  )
)

;; Public Functions
(define-public (record-estimation (estimated-points uint) (actual-points uint) (project-name (string-ascii 128)))
  (let
    (
      (record-id (var-get next-record-id))
      (variance (calculate-variance estimated-points actual-points))
      (current-time stacks-block-height)
    )
    (asserts! (> estimated-points u0) err-invalid-threshold)
    (asserts! (> actual-points u0) err-invalid-threshold)
    
    ;; Store record
    (map-set estimation-records
      { record-id: record-id }
      {
        estimated-points: estimated-points,
        actual-points: actual-points,
        variance-percentage: variance,
        submitter: tx-sender,
        timestamp: current-time,
        project-name: project-name,
        purged: false,
        retain-forever: false
      }
    )
    
    ;; Update user stats
    (match (map-get? user-amnesia-stats { user: tx-sender })
      stats
        (let
          (
            (new-total (+ (get total-records stats) u1))
            (new-avg (/ (+ (* (get avg-variance stats) (get total-records stats)) variance) new-total))
          )
          (map-set user-amnesia-stats
            { user: tx-sender }
            {
              total-records: new-total,
              purged-records: (get purged-records stats),
              avg-variance: new-avg,
              last-record-time: current-time,
              amnesia-score: (calculate-amnesia-score new-total (get purged-records stats) new-avg)
            }
          )
        )
      ;; First time user
      (map-set user-amnesia-stats
        { user: tx-sender }
        {
          total-records: u1,
          purged-records: u0,
          avg-variance: variance,
          last-record-time: current-time,
          amnesia-score: u0
        }
      )
    )
    
    ;; Update counters
    (var-set next-record-id (+ record-id u1))
    (var-set total-records (+ (var-get total-records) u1))
    
    (ok { record-id: record-id, variance: variance })
  )
)

(define-public (purge-record (record-id uint))
  (let
    (
      (record (unwrap! (map-get? estimation-records { record-id: record-id }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (can-purge tx-sender)) err-unauthorized)
    (asserts! (not (get purged record)) err-already-purged)
    (asserts! (not (get retain-forever record)) err-unauthorized)
    
    ;; Mark as purged
    (map-set estimation-records
      { record-id: record-id }
      (merge record { purged: true })
    )
    
    ;; Update user stats
    (unwrap! (match (map-get? user-amnesia-stats { user: (get submitter record) })
      stats
        (ok (let
          (
            (new-purged (+ (get purged-records stats) u1))
          )
          (map-set user-amnesia-stats
            { user: (get submitter record) }
            (merge stats {
              purged-records: new-purged,
              amnesia-score: (calculate-amnesia-score (get total-records stats) new-purged (get avg-variance stats))
            })
          )
        ))
      err-not-found
    ) err-not-found)
    
    ;; Update purge counter
    (var-set total-purged (+ (var-get total-purged) u1))
    
    (ok true)
  )
)

(define-public (set-retention-period (new-period uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (>= new-period minimum-retention) (<= new-period maximum-retention)) err-invalid-retention)
    (ok (var-set retention-period new-period))
  )
)

(define-public (set-amnesia-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-threshold u100) err-invalid-threshold)
    (ok (var-set amnesia-threshold new-threshold))
  )
)

(define-public (toggle-auto-purge)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set auto-purge-enabled (not (var-get auto-purge-enabled))))
  )
)

(define-public (mark-retain-forever (record-id uint))
  (let
    (
      (record (unwrap! (map-get? estimation-records { record-id: record-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (ok (map-set estimation-records
      { record-id: record-id }
      (merge record { retain-forever: true })
    ))
  )
)

;; Read-Only Functions
(define-read-only (get-record (record-id uint))
  (ok (unwrap! (map-get? estimation-records { record-id: record-id }) err-not-found))
)

(define-read-only (get-user-amnesia-stats (user principal))
  (ok (unwrap! (map-get? user-amnesia-stats { user: user }) err-not-found))
)

(define-read-only (get-amnesia-status)
  (ok {
    total-records: (var-get total-records),
    total-purged: (var-get total-purged),
    amnesia-threshold: (var-get amnesia-threshold),
    retention-period: (var-get retention-period),
    auto-purge-enabled: (var-get auto-purge-enabled),
    last-purge-block: (var-get last-purge-block)
  })
)

(define-read-only (check-if-purgeable (record-id uint))
  (match (map-get? estimation-records { record-id: record-id })
    record
      (ok {
        purgeable: (and
          (should-purge (get variance-percentage record) (get timestamp record))
          (not (get retain-forever record))
          (not (get purged record))
        ),
        variance: (get variance-percentage record),
        age: (- stacks-block-height (get timestamp record)),
        purged: (get purged record)
      })
    err-not-found
  )
)

(define-read-only (get-retention-info)
  (ok {
    retention-period: (var-get retention-period),
    minimum-retention: minimum-retention,
    maximum-retention: maximum-retention,
    current-block: stacks-block-height
  })
)

(define-read-only (get-next-record-id)
  (ok (var-get next-record-id))
)

;; Initialize contract owner with purge privileges
(map-set privileged-users { user: contract-owner } { can-purge: true })

;; title: retrospective-amnesia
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

