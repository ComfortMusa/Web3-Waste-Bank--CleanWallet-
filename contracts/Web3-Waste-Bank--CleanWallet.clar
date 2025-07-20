(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-registered (err u101))
(define-constant err-already-registered (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-insufficient-balance (err u104))
(define-constant err-bin-not-found (err u105))
(define-constant err-invalid-hub (err u106))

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

(define-public (register-collector)
    (let ((collector tx-sender))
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
    )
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
        
        (var-set collection-nonce (+ nonce u1))
        (ok true)
    )
)

(define-public (transfer-tokens (recipient principal) (amount uint))
    (let ((sender tx-sender))
        (asserts! (>= amount u0) err-invalid-amount)
        (try! (ft-transfer? clean-token amount sender recipient))
        (ok true)
    )
)

(define-read-only (get-collector-info (collector principal))
    (ok (unwrap! (map-get? waste-collectors collector) err-not-registered))
)

(define-read-only (get-bin-info (bin-id uint))
    (ok (unwrap! (map-get? smart-bins bin-id) err-bin-not-found))
)

(define-read-only (get-collection-record (record-id uint))
    (ok (unwrap! (map-get? collection-records record-id) err-bin-not-found))
)