;; Real Estate Tokenization Platform
;; A comprehensive smart contract for fractional property ownership and investment

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_PROPERTY_NOT_FOUND (err u101))
(define-constant ERR_INSUFFICIENT_FUNDS (err u102))
(define-constant ERR_INVALID_AMOUNT (err u103))
(define-constant ERR_PROPERTY_ALREADY_EXISTS (err u104))
(define-constant ERR_NO_DIVIDENDS_AVAILABLE (err u105))
(define-constant ERR_TRANSFER_FAILED (err u106))
(define-constant ERR_PROPERTY_NOT_ACTIVE (err u107))
(define-constant ERR_ALREADY_CLAIMED (err u108))

(define-constant PLATFORM_FEE u50) ;; 0.5% platform fee (50/10000)
(define-constant MANAGEMENT_FEE u200) ;; 2% annual management fee (200/10000)
(define-constant MIN_INVESTMENT u1000000) ;; Minimum investment: 1 STX in microSTX
(define-constant TOKENS_PER_PROPERTY u1000000) ;; 1M tokens per property for fractional ownership

;; Data Variables
(define-data-var next-property-id uint u1)
(define-data-var platform-treasury uint u0)
(define-data-var contract-paused bool false)

;; Data Maps
;; Property registry storing all property information
(define-map properties
    { property-id: uint }
    {
        owner: principal,
        property-address: (string-ascii 256),
        property-type: (string-ascii 64),
        total-value: uint,
        token-price: uint,
        tokens-issued: uint,
        tokens-sold: uint,
        active: bool,
        created-at: uint,
        dividend-pool: uint
    }
)

;; Token ownership tracking for each property
(define-map token-balances
    { property-id: uint, owner: principal }
    { balance: uint }
)

;; Total token supply per property
(define-map property-token-supply
    { property-id: uint }
    { total-supply: uint }
)

;; Investment history tracking
(define-map investments
    { property-id: uint, investor: principal, investment-id: uint }
    {
        amount-stx: uint,
        tokens-received: uint,
        timestamp: uint,
        price-per-token: uint
    }
)

;; Dividend distribution tracking
(define-map dividend-claims
    { property-id: uint, investor: principal, round: uint }
    { claimed: bool, amount: uint }
)

;; Property dividend rounds
(define-map dividend-rounds
    { property-id: uint }
    { current-round: uint, total-distributed: uint }
)

;; Investment counter for each property
(define-map investment-counters
    { property-id: uint }
    { counter: uint }
)

;; Private Functions

;; Calculate platform fee
(define-private (calculate-platform-fee (amount uint))
    (/ (* amount PLATFORM_FEE) u10000)
)

;; Calculate tokens to issue based on STX amount
(define-private (calculate-tokens (property-id uint) (stx-amount uint))
    (let 
        (
            (property (unwrap! (map-get? properties { property-id: property-id }) u0))
            (token-price (get token-price property))
        )
        (if (> token-price u0)
            (/ stx-amount token-price)
            u0
        )
    )
)

;; Update token balance
(define-private (update-token-balance (property-id uint) (investor principal) (amount uint))
    (let
        (
            (current-balance (default-to u0 (get balance (map-get? token-balances { property-id: property-id, owner: investor }))))
            (new-balance (+ current-balance amount))
        )
        (map-set token-balances 
            { property-id: property-id, owner: investor }
            { balance: new-balance }
        )
        new-balance
    )
)

;; Calculate dividend share for an investor
(define-private (calculate-dividend-share (property-id uint) (investor principal) (total-dividend uint))
    (let
        (
            (investor-tokens (default-to u0 (get balance (map-get? token-balances { property-id: property-id, owner: investor }))))
            (total-tokens (default-to u0 (get total-supply (map-get? property-token-supply { property-id: property-id }))))
        )
        (if (> total-tokens u0)
            (/ (* investor-tokens total-dividend) total-tokens)
            u0
        )
    )
)

;; Public Functions

;; Register a new property for tokenization
(define-public (register-property 
    (property-address (string-ascii 256))
    (property-type (string-ascii 64))
    (total-value uint)
    (token-price uint)
)
    (let
        (
            (property-id (var-get next-property-id))
        )
        (asserts! (not (var-get contract-paused)) ERR_UNAUTHORIZED)
        (asserts! (> total-value u0) ERR_INVALID_AMOUNT)
        (asserts! (> token-price u0) ERR_INVALID_AMOUNT)
        
        ;; Create property record
        (map-set properties
            { property-id: property-id }
            {
                owner: tx-sender,
                property-address: property-address,
                property-type: property-type,
                total-value: total-value,
                token-price: token-price,
                tokens-issued: TOKENS_PER_PROPERTY,
                tokens-sold: u0,
                active: true,
                created-at: stacks-block-height,
                dividend-pool: u0
            }
        )
        
        ;; Initialize token supply
        (map-set property-token-supply
            { property-id: property-id }
            { total-supply: TOKENS_PER_PROPERTY }
        )
        
        ;; Initialize investment counter
        (map-set investment-counters
            { property-id: property-id }
            { counter: u0 }
        )
        
        ;; Initialize dividend tracking
        (map-set dividend-rounds
            { property-id: property-id }
            { current-round: u0, total-distributed: u0 }
        )
        
        ;; Increment property ID counter
        (var-set next-property-id (+ property-id u1))
        
        (ok property-id)
    )
)

;; Purchase property tokens with STX
(define-public (purchase-tokens (property-id uint) (stx-amount uint))
    (let
        (
            (property (unwrap! (map-get? properties { property-id: property-id }) ERR_PROPERTY_NOT_FOUND))
            (tokens-to-buy (calculate-tokens property-id stx-amount))
            (platform-fee (calculate-platform-fee stx-amount))
            (net-amount (- stx-amount platform-fee))
            (property-owner (get owner property))
            (investment-counter (default-to u0 (get counter (map-get? investment-counters { property-id: property-id }))))
            (new-counter (+ investment-counter u1))
        )
        (asserts! (not (var-get contract-paused)) ERR_UNAUTHORIZED)
        (asserts! (get active property) ERR_PROPERTY_NOT_ACTIVE)
        (asserts! (>= stx-amount MIN_INVESTMENT) ERR_INVALID_AMOUNT)
        (asserts! (> tokens-to-buy u0) ERR_INVALID_AMOUNT)
        (asserts! (<= (+ (get tokens-sold property) tokens-to-buy) (get tokens-issued property)) ERR_INSUFFICIENT_FUNDS)
        
        ;; Transfer STX from investor to property owner (minus platform fee)
        (try! (stx-transfer? net-amount tx-sender property-owner))
        
        ;; Transfer platform fee to treasury
        (try! (stx-transfer? platform-fee tx-sender CONTRACT_OWNER))
        (var-set platform-treasury (+ (var-get platform-treasury) platform-fee))
        
        ;; Update token balance for investor
        (update-token-balance property-id tx-sender tokens-to-buy)
        
        ;; Record investment
        (map-set investments
            { property-id: property-id, investor: tx-sender, investment-id: new-counter }
            {
                amount-stx: stx-amount,
                tokens-received: tokens-to-buy,
                timestamp: stacks-block-height,
                price-per-token: (get token-price property)
            }
        )
        
        ;; Update investment counter
        (map-set investment-counters
            { property-id: property-id }
            { counter: new-counter }
        )
        
        ;; Update property with new tokens sold
        (map-set properties
            { property-id: property-id }
            (merge property { tokens-sold: (+ (get tokens-sold property) tokens-to-buy) })
        )
        
        (ok { tokens-purchased: tokens-to-buy, stx-spent: stx-amount, fee-paid: platform-fee })
    )
)

;; Transfer tokens between investors
(define-public (transfer-tokens (property-id uint) (recipient principal) (amount uint))
    (let
        (
            (sender-balance (default-to u0 (get balance (map-get? token-balances { property-id: property-id, owner: tx-sender }))))
            (recipient-balance (default-to u0 (get balance (map-get? token-balances { property-id: property-id, owner: recipient }))))
            (property (unwrap! (map-get? properties { property-id: property-id }) ERR_PROPERTY_NOT_FOUND))
        )
        (asserts! (not (var-get contract-paused)) ERR_UNAUTHORIZED)
        (asserts! (get active property) ERR_PROPERTY_NOT_ACTIVE)
        (asserts! (>= sender-balance amount) ERR_INSUFFICIENT_FUNDS)
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        
        ;; Update balances
        (map-set token-balances
            { property-id: property-id, owner: tx-sender }
            { balance: (- sender-balance amount) }
        )
        
        (map-set token-balances
            { property-id: property-id, owner: recipient }
            { balance: (+ recipient-balance amount) }
        )
        
        (ok { transferred: amount, from: tx-sender, to: recipient })
    )
)

;; Distribute dividends to token holders
(define-public (distribute-dividends (property-id uint))
    (let
        (
            (property (unwrap! (map-get? properties { property-id: property-id }) ERR_PROPERTY_NOT_FOUND))
            (dividend-info (unwrap! (map-get? dividend-rounds { property-id: property-id }) ERR_PROPERTY_NOT_FOUND))
            (new-round (+ (get current-round dividend-info) u1))
            (dividend-amount (get dividend-pool property))
        )
        (asserts! (is-eq tx-sender (get owner property)) ERR_UNAUTHORIZED)
        (asserts! (> dividend-amount u0) ERR_NO_DIVIDENDS_AVAILABLE)
        (asserts! (not (var-get contract-paused)) ERR_UNAUTHORIZED)
        
        ;; Update dividend round
        (map-set dividend-rounds
            { property-id: property-id }
            {
                current-round: new-round,
                total-distributed: (+ (get total-distributed dividend-info) dividend-amount)
            }
        )
        
        ;; Reset dividend pool
        (map-set properties
            { property-id: property-id }
            (merge property { dividend-pool: u0 })
        )
        
        (ok { round: new-round, amount-distributed: dividend-amount })
    )
)

;; Claim dividends for a specific round
(define-public (claim-dividends (property-id uint) (round uint))
    (let
        (
            (property (unwrap! (map-get? properties { property-id: property-id }) ERR_PROPERTY_NOT_FOUND))
            (dividend-info (unwrap! (map-get? dividend-rounds { property-id: property-id }) ERR_PROPERTY_NOT_FOUND))
            (already-claimed (default-to false (get claimed (map-get? dividend-claims { property-id: property-id, investor: tx-sender, round: round }))))
            (dividend-share (calculate-dividend-share property-id tx-sender (get total-distributed dividend-info)))
        )
        (asserts! (not already-claimed) ERR_ALREADY_CLAIMED)
        (asserts! (<= round (get current-round dividend-info)) ERR_INVALID_AMOUNT)
        (asserts! (> dividend-share u0) ERR_NO_DIVIDENDS_AVAILABLE)
        (asserts! (not (var-get contract-paused)) ERR_UNAUTHORIZED)
        
        ;; Mark as claimed
        (map-set dividend-claims
            { property-id: property-id, investor: tx-sender, round: round }
            { claimed: true, amount: dividend-share }
        )
        
        ;; Transfer dividend to investor
        (try! (stx-transfer? dividend-share (get owner property) tx-sender))
        
        (ok { amount-claimed: dividend-share, round: round })
    )
)

;; Add funds to dividend pool (called by property owner)
(define-public (add-to-dividend-pool (property-id uint) (amount uint))
    (let
        (
            (property (unwrap! (map-get? properties { property-id: property-id }) ERR_PROPERTY_NOT_FOUND))
        )
        (asserts! (is-eq tx-sender (get owner property)) ERR_UNAUTHORIZED)
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        (asserts! (not (var-get contract-paused)) ERR_UNAUTHORIZED)
        
        ;; Transfer STX to contract for dividend pool
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        
        ;; Update dividend pool
        (map-set properties
            { property-id: property-id }
            (merge property { dividend-pool: (+ (get dividend-pool property) amount) })
        )
        
        (ok { added-amount: amount, new-pool-total: (+ (get dividend-pool property) amount) })
    )
)

;; Read-only functions

;; Get property information
(define-read-only (get-property (property-id uint))
    (map-get? properties { property-id: property-id })
)

;; Get token balance for an investor
(define-read-only (get-token-balance (property-id uint) (investor principal))
    (default-to u0 (get balance (map-get? token-balances { property-id: property-id, owner: investor })))
)

;; Get investment details
(define-read-only (get-investment (property-id uint) (investor principal) (investment-id uint))
    (map-get? investments { property-id: property-id, investor: investor, investment-id: investment-id })
)

;; Get dividend information
(define-read-only (get-dividend-info (property-id uint))
    (map-get? dividend-rounds { property-id: property-id })
)

;; Check if dividends are claimed
(define-read-only (get-dividend-claim-status (property-id uint) (investor principal) (round uint))
    (default-to false (get claimed (map-get? dividend-claims { property-id: property-id, investor: investor, round: round })))
)

;; Get platform treasury balance
(define-read-only (get-platform-treasury)
    (var-get platform-treasury)
)

;; Get next property ID
(define-read-only (get-next-property-id)
    (var-get next-property-id)
)

;; Contract management functions (only owner)

;; Pause/unpause contract
(define-public (toggle-contract-pause)
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (var-set contract-paused (not (var-get contract-paused)))
        (ok (var-get contract-paused))
    )
)

;; Emergency withdrawal function (owner only)
(define-public (emergency-withdraw (amount uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (var-get contract-paused) ERR_UNAUTHORIZED)
        (try! (as-contract (stx-transfer? amount tx-sender CONTRACT_OWNER)))
        (ok amount)
    )
)

