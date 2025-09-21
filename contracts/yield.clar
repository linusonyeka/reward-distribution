;; Autonomous Reward Distribution System

;; Constants
(define-constant PROTOCOL-STEWARD tx-sender)
(define-constant ERR-UNAUTHORIZED-ACCESS (err u100))
(define-constant ERR-INSUFFICIENT-REWARDS (err u101))
(define-constant ERR-TRANSFER-EXECUTION-FAILED (err u102))
(define-constant ERR-INVALID-AMOUNT (err u103))
(define-constant ERR-BALANCE-SYNC-FAILED (err u104))
(define-constant ERR-MATURATION-PERIOD-PENDING (err u105))
(define-constant ERR-NO-DORMANT-REWARDS (err u106))
(define-constant MATURATION-BLOCK-THRESHOLD u10000)

;; Protocol state variables
(define-data-var accumulated-yield-reservoir uint u0)
(define-data-var yield-coefficient-per-unit uint u0)
(define-data-var last-distribution-block uint u0)
(define-data-var total-committed-assets uint u0)
(define-data-var total-harvested-yields uint u0)

;; Participant tracking maps
(define-map participant-harvested-yields principal uint)
(define-map participant-committed-balance principal uint)

;; Read-only functions
(define-read-only (get-current-yield-coefficient)
  (var-get yield-coefficient-per-unit)
)

(define-read-only (get-harvestable-yield (participant principal))
  (let (
    (committed-balance (stx-get-balance participant))
    (already-harvested (default-to u0 (map-get? participant-harvested-yields participant)))
    (total-yield-entitlement (* committed-balance (var-get yield-coefficient-per-unit)))
  )
    (if (> total-yield-entitlement already-harvested)
        (- total-yield-entitlement already-harvested)
        u0)
  )
)

(define-read-only (get-protocol-treasury-balance)
  (stx-get-balance (as-contract tx-sender))
)

;; Internal protocol functions
(define-private (recalibrate-yield-coefficient (fresh-yield-injection uint))
  (let (
    (committed-asset-pool (var-get total-committed-assets))
    (enhanced-yield-reservoir (+ (var-get accumulated-yield-reservoir) fresh-yield-injection))
  )
    (if (> committed-asset-pool u0)
        (var-set yield-coefficient-per-unit (/ enhanced-yield-reservoir committed-asset-pool))
        (var-set yield-coefficient-per-unit u0))
    (var-set accumulated-yield-reservoir enhanced-yield-reservoir)
  )
)

;; External protocol functions
(define-public (inject-yield-rewards (reward-injection-amount uint))
  (begin
    (asserts! (is-eq tx-sender PROTOCOL-STEWARD) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (> reward-injection-amount u0) ERR-INVALID-AMOUNT)
    (try! (stx-transfer? reward-injection-amount tx-sender (as-contract tx-sender)))
    (recalibrate-yield-coefficient reward-injection-amount)
    (var-set last-distribution-block block-height)
    (ok true)
  )
)

(define-public (synchronize-commitment-balance)
  (let (
    (current-committed-balance (stx-get-balance tx-sender))
    (previous-committed-balance (default-to u0 (map-get? participant-committed-balance tx-sender)))
  )
    (map-set participant-committed-balance tx-sender current-committed-balance)
    (var-set total-committed-assets (+ (var-get total-committed-assets) (- current-committed-balance previous-committed-balance)))
    (ok current-committed-balance)
  )
)

(define-public (harvest-accumulated-yield)
  (let (
    (committed-balance (unwrap! (synchronize-commitment-balance) ERR-BALANCE-SYNC-FAILED))
    (harvestable-amount (get-harvestable-yield tx-sender))
  )
    (asserts! (> harvestable-amount u0) ERR-INSUFFICIENT-REWARDS)
    (map-set participant-harvested-yields tx-sender 
             (+ (default-to u0 (map-get? participant-harvested-yields tx-sender)) harvestable-amount))
    (var-set total-harvested-yields (+ (var-get total-harvested-yields) harvestable-amount))
    (as-contract (stx-transfer? harvestable-amount tx-sender tx-sender))
  )
)

(define-public (recalibrate-total-committed-assets)
  (begin
    (asserts! (is-eq tx-sender PROTOCOL-STEWARD) ERR-UNAUTHORIZED-ACCESS)
    (var-set total-committed-assets (stx-get-balance (as-contract tx-sender)))
    (ok (var-get total-committed-assets))
  )
)

(define-public (recover-dormant-yield-reserves)
  (let (
    (current-block-height block-height)
    (last-reward-distribution-block (var-get last-distribution-block))
    (dormant-yield-amount (- (var-get accumulated-yield-reservoir) (var-get total-harvested-yields)))
  )
    (asserts! (is-eq tx-sender PROTOCOL-STEWARD) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (> (- current-block-height last-reward-distribution-block) MATURATION-BLOCK-THRESHOLD) ERR-MATURATION-PERIOD-PENDING)
    (asserts! (> dormant-yield-amount u0) ERR-NO-DORMANT-REWARDS)
    (var-set accumulated-yield-reservoir (- (var-get accumulated-yield-reservoir) dormant-yield-amount))
    (as-contract (stx-transfer? dormant-yield-amount tx-sender PROTOCOL-STEWARD))
  )
)

;; Protocol initialization
(begin
  (var-set accumulated-yield-reservoir u0)
  (var-set yield-coefficient-per-unit u0)
  (var-set last-distribution-block block-height)
  (var-set total-committed-assets u0)
  (var-set total-harvested-yields u0)
)