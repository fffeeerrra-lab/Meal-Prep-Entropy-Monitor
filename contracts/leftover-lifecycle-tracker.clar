;; leftover-lifecycle-tracker
;; Models the transition from 'planned lunch' to 'science experiment'
;; Tracks meal preparation lifecycle from fresh container to forgotten experiment

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-invalid-timestamp (err u105))

;; Status constants
(define-constant status-fresh u1)
(define-constant status-good u2)
(define-constant status-questionable u3)
(define-constant status-biohazard u4)
(define-constant status-consumed u5)
(define-constant status-disposed u6)

;; Time thresholds (in seconds)
(define-constant fresh-threshold u259200)      ;; 3 days
(define-constant good-threshold u432000)       ;; 5 days
(define-constant questionable-threshold u604800) ;; 7 days

;; Data Variables
(define-data-var meal-id-nonce uint u0)
(define-data-var total-meals-tracked uint u0)
(define-data-var total-meals-consumed uint u0)
(define-data-var total-meals-wasted uint u0)

;; Data Maps
(define-map meals
  { meal-id: uint }
  {
    owner: principal,
    meal-name: (string-ascii 100),
    prep-timestamp: uint,
    last-checked: uint,
    current-status: uint,
    container-type: (string-ascii 50),
    portion-size: uint,
    consumed: bool,
    disposed: bool
  }
)

(define-map user-meal-count
  { user: principal }
  { count: uint, consumed: uint, wasted: uint }
)

(define-map status-history
  { meal-id: uint, timestamp: uint }
  { status: uint, age-in-seconds: uint }
)

;; Private Functions

(define-private (calculate-meal-age (prep-time uint) (current-time uint))
  (if (>= current-time prep-time)
    (- current-time prep-time)
    u0
  )
)

(define-private (determine-status-by-age (age uint))
  (if (<= age fresh-threshold)
    status-fresh
    (if (<= age good-threshold)
      status-good
      (if (<= age questionable-threshold)
        status-questionable
        status-biohazard
      )
    )
  )
)

(define-private (update-user-stats (user principal) (consumed bool) (wasted bool))
  (let
    (
      (current-stats (default-to 
        { count: u0, consumed: u0, wasted: u0 } 
        (map-get? user-meal-count { user: user })
      ))
    )
    (map-set user-meal-count
      { user: user }
      {
        count: (+ (get count current-stats) u1),
        consumed: (if consumed (+ (get consumed current-stats) u1) (get consumed current-stats)),
        wasted: (if wasted (+ (get wasted current-stats) u1) (get wasted current-stats))
      }
    )
  )
)

;; Public Functions

(define-public (register-meal (meal-name (string-ascii 100)) (container-type (string-ascii 50)) (portion-size uint))
  (let
    (
      (new-meal-id (+ (var-get meal-id-nonce) u1))
      (current-time stacks-block-height)
    )
    (asserts! (> (len meal-name) u0) err-invalid-status)
    (map-set meals
      { meal-id: new-meal-id }
      {
        owner: tx-sender,
        meal-name: meal-name,
        prep-timestamp: current-time,
        last-checked: current-time,
        current-status: status-fresh,
        container-type: container-type,
        portion-size: portion-size,
        consumed: false,
        disposed: false
      }
    )
    (var-set meal-id-nonce new-meal-id)
    (var-set total-meals-tracked (+ (var-get total-meals-tracked) u1))
    (update-user-stats tx-sender false false)
    (ok new-meal-id)
  )
)

(define-public (check-meal-status (meal-id uint))
  (let
    (
      (meal-data (unwrap! (map-get? meals { meal-id: meal-id }) err-not-found))
      (current-time stacks-block-height)
      (meal-age (calculate-meal-age (get prep-timestamp meal-data) current-time))
      (new-status (determine-status-by-age meal-age))
    )
    (map-set meals
      { meal-id: meal-id }
      (merge meal-data { 
        last-checked: current-time,
        current-status: new-status
      })
    )
    (map-set status-history
      { meal-id: meal-id, timestamp: current-time }
      { status: new-status, age-in-seconds: meal-age }
    )
    (ok { status: new-status, age: meal-age })
  )
)

(define-public (mark-meal-consumed (meal-id uint))
  (let
    (
      (meal-data (unwrap! (map-get? meals { meal-id: meal-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner meal-data)) err-unauthorized)
    (asserts! (not (get consumed meal-data)) err-invalid-status)
    (asserts! (not (get disposed meal-data)) err-invalid-status)
    (map-set meals
      { meal-id: meal-id }
      (merge meal-data { 
        consumed: true,
        current-status: status-consumed
      })
    )
    (var-set total-meals-consumed (+ (var-get total-meals-consumed) u1))
    (let
      (
        (user-stats (unwrap! (map-get? user-meal-count { user: tx-sender }) err-not-found))
      )
      (map-set user-meal-count
        { user: tx-sender }
        (merge user-stats { consumed: (+ (get consumed user-stats) u1) })
      )
    )
    (ok true)
  )
)

(define-public (mark-meal-disposed (meal-id uint))
  (let
    (
      (meal-data (unwrap! (map-get? meals { meal-id: meal-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner meal-data)) err-unauthorized)
    (asserts! (not (get consumed meal-data)) err-invalid-status)
    (asserts! (not (get disposed meal-data)) err-invalid-status)
    (map-set meals
      { meal-id: meal-id }
      (merge meal-data { 
        disposed: true,
        current-status: status-disposed
      })
    )
    (var-set total-meals-wasted (+ (var-get total-meals-wasted) u1))
    (let
      (
        (user-stats (unwrap! (map-get? user-meal-count { user: tx-sender }) err-not-found))
      )
      (map-set user-meal-count
        { user: tx-sender }
        (merge user-stats { wasted: (+ (get wasted user-stats) u1) })
      )
    )
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-meal-info (meal-id uint))
  (ok (map-get? meals { meal-id: meal-id }))
)

(define-read-only (get-user-statistics (user principal))
  (ok (map-get? user-meal-count { user: user }))
)

(define-read-only (get-global-statistics)
  (ok {
    total-tracked: (var-get total-meals-tracked),
    total-consumed: (var-get total-meals-consumed),
    total-wasted: (var-get total-meals-wasted)
  })
)

(define-read-only (get-current-meal-id)
  (ok (var-get meal-id-nonce))
)

(define-read-only (calculate-accountability-score (user principal))
  (let
    (
      (stats (unwrap! (map-get? user-meal-count { user: user }) err-not-found))
      (total-meals (get count stats))
      (consumed-meals (get consumed stats))
    )
    (if (is-eq total-meals u0)
      (ok u0)
      (ok (/ (* consumed-meals u100) total-meals))
    )
  )
)

