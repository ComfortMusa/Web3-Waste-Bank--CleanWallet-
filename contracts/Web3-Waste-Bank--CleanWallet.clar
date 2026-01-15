(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-registered (err u101))
(define-constant err-already-registered (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-insufficient-balance (err u104))
(define-constant err-bin-not-found (err u105))
(define-constant err-invalid-hub (err u106))
(define-constant err-week-not-ended (err u107))
(define-constant err-paused (err u108))

(define-fungible-token clean-token)

(define-map waste-collectors 
    principal 
    {
        registered: bool,
        total-collections: uint,
        reputation-score: uint
    }
)

(define-map smart-bins 
    uint 
    {
        location: (string-ascii 64),
        hub-operator: principal,
        active: bool,
        total-collections: uint
    }
)

(define-map collection-records
    uint 
    {
        collector: principal,
        bin-id: uint,
        amount: uint,
        timestamp: uint
    }
)

(define-data-var collection-nonce uint u0)
(define-data-var token-per-kg uint u10)
(define-data-var current-week uint u0)
(define-data-var week-start-block uint u0)
(define-data-var paused bool false)

(define-map weekly-stats 
    {collector: principal, week: uint} 
    {
        collections: uint,
        weight-collected: uint
    }
)

(define-map weekly-leaderboard 
    {week: uint, rank: uint} 
    {
        collector: principal,
        total-weight: uint,
        bonus-awarded: bool
    }
)
(define-map maintenance-reports
     {bin-id: uint, reporter: principal}
     {
         issue: (string-ascii 128),
         timestamp: uint,
         resolved: bool
     }
 )

(define-map staked-tokens principal uint)

(define-read-only (get-collector-info (collector principal))
    (ok (unwrap! (map-get? waste-collectors collector) err-not-registered))
)

(define-read-only (get-bin-info (bin-id uint))
    (ok (unwrap! (map-get? smart-bins bin-id) err-bin-not-found))
)

(define-read-only (get-collection-record (record-id uint))
    (ok (unwrap! (map-get? collection-records record-id) err-bin-not-found))
)

(define-read-only (get-current-week)
    (let ((blocks-passed (- burn-block-height (var-get week-start-block))))
        (+ (var-get current-week) (/ blocks-passed u1008))
    )
)
(define-read-only (get-maintenance-report (bin-id uint) (reporter principal))
    (ok (map-get? maintenance-reports {bin-id: bin-id, reporter: reporter}))
)

(define-read-only (get-weekly-stats (collector principal) (week uint))
    (ok (default-to {collections: u0, weight-collected: u0} (map-get? weekly-stats {collector: collector, week: week})))
)

(define-read-only (get-leaderboard-entry (week uint) (rank uint))
     (ok (map-get? weekly-leaderboard {week: week, rank: rank}))
 )

(define-read-only (get-staked-balance (user principal))
     (ok (default-to u0 (map-get? staked-tokens user)))
 )

(define-public (register-collector)
    (let ((collector tx-sender))
        (asserts! (not (var-get paused)) err-paused)
        (asserts! (not (default-to false (get registered (map-get? waste-collectors collector)))) err-already-registered)
        (ok (map-set waste-collectors
            collector
            {
                registered: true,
                total-collections: u0,
                reputation-score: u100
            }
        ))
    )
)

(define-public (register-smart-bin (bin-id uint) (location (string-ascii 64)))
    (begin
        (asserts! (not (var-get paused)) err-paused)
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (map-set smart-bins
            bin-id
            {
                location: location,
                hub-operator: contract-owner,
                active: true,
                total-collections: u0
            }
        ))
    )
)

(define-public (record-waste-collection (bin-id uint) (weight uint))
    (let (
        (collector tx-sender)
        (nonce (var-get collection-nonce))
        (bin (unwrap! (map-get? smart-bins bin-id) err-bin-not-found))
        (collector-data (unwrap! (map-get? waste-collectors collector) err-not-registered))
        (week (get-current-week))
        (weekly-key {collector: collector, week: week})
        (current-stats (default-to {collections: u0, weight-collected: u0} (map-get? weekly-stats weekly-key)))
    )
        (asserts! (not (var-get paused)) err-paused)
        (asserts! (> weight u0) err-invalid-amount)
        (asserts! (get active bin) err-bin-not-found)

        (try! (ft-mint? clean-token (* weight (var-get token-per-kg)) collector))

        (map-set collection-records nonce
            {
                collector: collector,
                bin-id: bin-id,
                amount: weight,
                timestamp: burn-block-height
            }
        )

        (map-set waste-collectors collector
            (merge collector-data
                {
                    total-collections: (+ (get total-collections collector-data) u1)
                }
            )
        )

        (map-set smart-bins bin-id
            (merge bin
                {
                    total-collections: (+ (get total-collections bin) u1)
                }
            )
        )

        (map-set weekly-stats weekly-key
            {
                collections: (+ (get collections current-stats) u1),
                weight-collected: (+ (get weight-collected current-stats) weight)
            }
        )

        (var-set collection-nonce (+ nonce u1))
        (ok true)
    )
)

(define-public (transfer-tokens (recipient principal) (amount uint))
    (let ((sender tx-sender))
        (asserts! (not (var-get paused)) err-paused)
        (asserts! (>= amount u0) err-invalid-amount)
        (try! (ft-transfer? clean-token amount sender recipient))
        (ok true)
    )
)

(define-public (advance-week)
    (let (
        (new-week (get-current-week))
        (current (var-get current-week))
    )
        (asserts! (not (var-get paused)) err-paused)
        (asserts! (> new-week current) err-week-not-ended)
        (var-set current-week new-week)
        (var-set week-start-block burn-block-height)
        (ok new-week)
    )
)

(define-public (finalize-weekly-leaderboard (week uint) (top-collectors (list 3 principal)))
    (begin
        (asserts! (not (var-get paused)) err-paused)
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (< week (get-current-week)) err-week-not-ended)
        
        (fold finalize-collector-ranking top-collectors {week: week, rank: u1})
        (ok true)
    )
)

(define-private (finalize-collector-ranking (collector principal) (context {week: uint, rank: uint}))
    (let (
        (week (get week context))
        (rank (get rank context))
        (weekly-key {collector: collector, week: week})
        (stats (default-to {collections: u0, weight-collected: u0} (map-get? weekly-stats weekly-key)))
        (bonus-amount (* (get weight-collected stats) u5))
    )
        (map-set weekly-leaderboard {week: week, rank: rank}
            {
                collector: collector,
                total-weight: (get weight-collected stats),
                bonus-awarded: false
            }
        )
        
        (if (and (> bonus-amount u0) (<= rank u3))
            (begin
                (unwrap-panic (ft-mint? clean-token bonus-amount collector))
                (map-set weekly-leaderboard {week: week, rank: rank}
                    {
                        collector: collector,
                        total-weight: (get weight-collected stats),
                        bonus-awarded: true
                    }
                )
            )
            true
        )
        
        {week: week, rank: (+ rank u1)}
    )
)

(define-public (pause-contract)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set paused true)
        (ok true)
    )
)

(define-public (unpause-contract)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set paused false)
        (ok true)
    )
)
(define-public (report-bin-maintenance (bin-id uint) (issue (string-ascii 128)))
    (let ((collector tx-sender))
        (asserts! (not (var-get paused)) err-paused)
        (asserts! (is-some (map-get? waste-collectors collector)) err-not-registered)
        (asserts! (is-some (map-get? smart-bins bin-id)) err-bin-not-found)
        (ok (map-set maintenance-reports
            {bin-id: bin-id, reporter: collector}
            {
                issue: issue,
                timestamp: burn-block-height,
                resolved: false
            }
        ))
    )
)
(define-public (resolve-maintenance-report (bin-id uint) (reporter principal))
     (begin
         (asserts! (is-eq tx-sender contract-owner) err-owner-only)
         (asserts! (is-some (map-get? maintenance-reports {bin-id: bin-id, reporter: reporter})) err-bin-not-found)
         (ok (map-set maintenance-reports
             {bin-id: bin-id, reporter: reporter}
             (merge (unwrap-panic (map-get? maintenance-reports {bin-id: bin-id, reporter: reporter}))
                 {resolved: true}
             )
         ))
     )
 )

(define-public (stake-tokens (amount uint))
     (let ((user tx-sender))
         (asserts! (not (var-get paused)) err-paused)
         (asserts! (> amount u0) err-invalid-amount)
         (asserts! (>= (ft-get-balance clean-token user) amount) err-insufficient-balance)
         (try! (ft-transfer? clean-token amount user (as-contract tx-sender)))
         (map-set staked-tokens user (+ (default-to u0 (map-get? staked-tokens user)) amount))
         (ok true)
     )
 )

(define-public (unstake-tokens (amount uint))
     (let ((user tx-sender) (current-stake (default-to u0 (map-get? staked-tokens user))))
         (asserts! (not (var-get paused)) err-paused)
         (asserts! (> amount u0) err-invalid-amount)
         (asserts! (>= current-stake amount) err-insufficient-balance)
         (try! (as-contract (ft-transfer? clean-token amount tx-sender user)))
         (map-set staked-tokens user (- current-stake amount))
         (ok true)
     )
 )

(define-constant burn-rate u100)

(define-public (burn-for-reputation (amount uint))
     (let (
         (collector tx-sender)
         (collector-data (unwrap! (map-get? waste-collectors collector) err-not-registered))
         (reputation-increase (/ amount burn-rate))
     )
         (asserts! (not (var-get paused)) err-paused)
         (asserts! (> amount u0) err-invalid-amount)
         (asserts! (>= (ft-get-balance clean-token collector) amount) err-insufficient-balance)
         (try! (ft-burn? clean-token amount collector))
         (map-set waste-collectors collector
             (merge collector-data
                 {
                     reputation-score: (+ (get reputation-score collector-data) reputation-increase)
                 }
             )
         )
         (ok true)
     )
 )