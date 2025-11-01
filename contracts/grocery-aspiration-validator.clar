;; grocery-aspiration-validator
;; Flags produce purchases inconsistent with historical chopping rates
;; Analyzes grocery shopping behavior against actual meal preparation patterns

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-invalid-input (err u202))
(define-constant err-unauthorized (err u203))
(define-constant err-already-processed (err u204))

;; Category constants
(define-constant category-produce u1)
(define-constant category-protein u2)
(define-constant category-grains u3)
(define-constant category-dairy u4)
(define-constant category-other u5)

;; Waste level thresholds
(define-constant low-waste-threshold u20)    ;; 20% waste
(define-constant medium-waste-threshold u50) ;; 50% waste
(define-constant high-waste-threshold u80)   ;; 80% waste

;; Data Variables
(define-data-var purchase-id-nonce uint u0)
(define-data-var total-purchases uint u0)
(define-data-var total-items-purchased uint u0)
(define-data-var total-items-used uint u0)
(define-data-var total-items-wasted uint u0)

;; Data Maps
(define-map purchases
  { purchase-id: uint }
  {
    user: principal,
    item-name: (string-ascii 100),
    category: uint,
    quantity: uint,
    purchase-timestamp: uint,
    expected-use-by: uint,
    actual-used: uint,
    marked-wasted: uint,
    processed: bool
  }
)

(define-map user-purchase-stats
  { user: principal }
  {
    total-purchases: uint,
    total-quantity: uint,
    total-used: uint,
    total-wasted: uint
  }
)

(define-map item-history
  { user: principal, item-name: (string-ascii 100) }
  {
    times-purchased: uint,
    total-quantity-purchased: uint,
    total-quantity-used: uint,
    average-usage-rate: uint
  }
)

(define-map category-stats
  { user: principal, category: uint }
  {
    purchases: uint,
    total-quantity: uint,
    used-quantity: uint,
    waste-percentage: uint
  }
)

;; Private Functions

(define-private (calculate-usage-rate (used uint) (purchased uint))
  (if (is-eq purchased u0)
    u0
    (/ (* used u100) purchased)
  )
)

(define-private (calculate-waste-rate (wasted uint) (purchased uint))
  (if (is-eq purchased u0)
    u0
    (/ (* wasted u100) purchased)
  )
)

(define-private (update-user-purchase-stats (user principal) (quantity uint))
  (let
    (
      (current-stats (default-to
        { total-purchases: u0, total-quantity: u0, total-used: u0, total-wasted: u0 }
        (map-get? user-purchase-stats { user: user })
      ))
    )
    (map-set user-purchase-stats
      { user: user }
      {
        total-purchases: (+ (get total-purchases current-stats) u1),
        total-quantity: (+ (get total-quantity current-stats) quantity),
        total-used: (get total-used current-stats),
        total-wasted: (get total-wasted current-stats)
      }
    )
  )
)

(define-private (update-item-history (user principal) (item-name (string-ascii 100)) (quantity uint))
  (let
    (
      (current-history (default-to
        { times-purchased: u0, total-quantity-purchased: u0, total-quantity-used: u0, average-usage-rate: u0 }
        (map-get? item-history { user: user, item-name: item-name })
      ))
    )
    (map-set item-history
      { user: user, item-name: item-name }
      {
        times-purchased: (+ (get times-purchased current-history) u1),
        total-quantity-purchased: (+ (get total-quantity-purchased current-history) quantity),
        total-quantity-used: (get total-quantity-used current-history),
        average-usage-rate: (get average-usage-rate current-history)
      }
    )
  )
)

(define-private (update-category-stats (user principal) (category uint) (quantity uint))
  (let
    (
      (current-stats (default-to
        { purchases: u0, total-quantity: u0, used-quantity: u0, waste-percentage: u0 }
        (map-get? category-stats { user: user, category: category })
      ))
    )
    (map-set category-stats
      { user: user, category: category }
      {
        purchases: (+ (get purchases current-stats) u1),
        total-quantity: (+ (get total-quantity current-stats) quantity),
        used-quantity: (get used-quantity current-stats),
        waste-percentage: (get waste-percentage current-stats)
      }
    )
  )
)

;; Public Functions

(define-public (log-purchase (item-name (string-ascii 100)) (category uint) (quantity uint) (expected-use-days uint))
  (let
    (
      (new-purchase-id (+ (var-get purchase-id-nonce) u1))
      (current-time stacks-block-height)
      (expected-use-by (+ current-time expected-use-days))
    )
    (asserts! (> (len item-name) u0) err-invalid-input)
    (asserts! (> quantity u0) err-invalid-input)
    (asserts! (<= category category-other) err-invalid-input)
    (map-set purchases
      { purchase-id: new-purchase-id }
      {
        user: tx-sender,
        item-name: item-name,
        category: category,
        quantity: quantity,
        purchase-timestamp: current-time,
        expected-use-by: expected-use-by,
        actual-used: u0,
        marked-wasted: u0,
        processed: false
      }
    )
    (var-set purchase-id-nonce new-purchase-id)
    (var-set total-purchases (+ (var-get total-purchases) u1))
    (var-set total-items-purchased (+ (var-get total-items-purchased) quantity))
    (update-user-purchase-stats tx-sender quantity)
    (update-item-history tx-sender item-name quantity)
    (update-category-stats tx-sender category quantity)
    (ok new-purchase-id)
  )
)

(define-public (mark-item-used (purchase-id uint) (quantity-used uint))
  (let
    (
      (purchase-data (unwrap! (map-get? purchases { purchase-id: purchase-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get user purchase-data)) err-unauthorized)
    (asserts! (<= quantity-used (get quantity purchase-data)) err-invalid-input)
    (map-set purchases
      { purchase-id: purchase-id }
      (merge purchase-data { actual-used: (+ (get actual-used purchase-data) quantity-used) })
    )
    (var-set total-items-used (+ (var-get total-items-used) quantity-used))
    (let
      (
        (user-stats (unwrap! (map-get? user-purchase-stats { user: tx-sender }) err-not-found))
      )
      (map-set user-purchase-stats
        { user: tx-sender }
        (merge user-stats { total-used: (+ (get total-used user-stats) quantity-used) })
      )
    )
    (let
      (
        (item-hist (unwrap! (map-get? item-history { user: tx-sender, item-name: (get item-name purchase-data) }) err-not-found))
      )
      (map-set item-history
        { user: tx-sender, item-name: (get item-name purchase-data) }
        (merge item-hist { total-quantity-used: (+ (get total-quantity-used item-hist) quantity-used) })
      )
    )
    (ok true)
  )
)

(define-public (mark-item-wasted (purchase-id uint) (quantity-wasted uint))
  (let
    (
      (purchase-data (unwrap! (map-get? purchases { purchase-id: purchase-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get user purchase-data)) err-unauthorized)
    (asserts! (<= (+ (get actual-used purchase-data) quantity-wasted) (get quantity purchase-data)) err-invalid-input)
    (map-set purchases
      { purchase-id: purchase-id }
      (merge purchase-data { marked-wasted: (+ (get marked-wasted purchase-data) quantity-wasted) })
    )
    (var-set total-items-wasted (+ (var-get total-items-wasted) quantity-wasted))
    (let
      (
        (user-stats (unwrap! (map-get? user-purchase-stats { user: tx-sender }) err-not-found))
      )
      (map-set user-purchase-stats
        { user: tx-sender }
        (merge user-stats { total-wasted: (+ (get total-wasted user-stats) quantity-wasted) })
      )
    )
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-purchase-info (purchase-id uint))
  (ok (map-get? purchases { purchase-id: purchase-id }))
)

(define-read-only (get-user-stats (user principal))
  (ok (map-get? user-purchase-stats { user: user }))
)

(define-read-only (get-item-history (user principal) (item-name (string-ascii 100)))
  (ok (map-get? item-history { user: user, item-name: item-name }))
)

(define-read-only (get-category-stats (user principal) (category uint))
  (ok (map-get? category-stats { user: user, category: category }))
)

(define-read-only (get-global-stats)
  (ok {
    total-purchases: (var-get total-purchases),
    total-items-purchased: (var-get total-items-purchased),
    total-items-used: (var-get total-items-used),
    total-items-wasted: (var-get total-items-wasted)
  })
)

(define-read-only (calculate-user-waste-score (user principal))
  (let
    (
      (stats (unwrap! (map-get? user-purchase-stats { user: user }) err-not-found))
      (total-quantity (get total-quantity stats))
      (total-wasted (get total-wasted stats))
    )
    (if (is-eq total-quantity u0)
      (ok u0)
      (ok (calculate-waste-rate total-wasted total-quantity))
    )
  )
)

(define-read-only (get-aspiration-reality-gap (user principal) (item-name (string-ascii 100)))
  (let
    (
      (history (unwrap! (map-get? item-history { user: user, item-name: item-name }) err-not-found))
      (purchased (get total-quantity-purchased history))
      (used (get total-quantity-used history))
    )
    (if (is-eq purchased u0)
      (ok u0)
      (ok (- u100 (calculate-usage-rate used purchased)))
    )
  )
)

