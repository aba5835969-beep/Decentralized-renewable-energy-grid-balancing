;; Decentralized Renewable Energy Grid Balancer
;; Forecasts renewable generation, matches supply with demand,
;; coordinates battery storage, and settles peer-to-peer energy trades

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-insufficient-balance (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-already-registered (err u105))
(define-constant err-battery-full (err u106))
(define-constant err-battery-empty (err u107))
(define-constant err-invalid-trade (err u108))

;; Energy units in Wh (Watt-hours)
(define-constant min-trade-amount u100)
(define-constant max-battery-cycles u10000)

;; Data Variables
(define-data-var prosumer-counter uint u0)
(define-data-var battery-counter uint u0)
(define-data-var trade-counter uint u0)
(define-data-var generation-record-counter uint u0)
(define-data-var total-energy-traded uint u0)

;; Data Maps

;; Prosumer registration
(define-map prosumers
  { prosumer-id: uint }
  {
    owner: principal,
    energy-type: (string-ascii 20),
    capacity: uint,
    location: (string-ascii 100),
    registered-at: uint,
    is-active: bool,
    total-generated: uint,
    total-consumed: uint
  }
)

;; Principal to prosumer ID mapping
(define-map principal-to-prosumer
  { owner: principal }
  { prosumer-id: uint }
)

;; Generation records
(define-map generation-records
  { record-id: uint }
  {
    prosumer-id: uint,
    amount: uint,
    timestamp: uint,
    forecast: uint,
    actual: uint,
    weather-factor: uint
  }
)

;; Energy balance tracking
(define-map energy-balances
  { prosumer-id: uint }
  {
    available: uint,
    reserved: uint,
    consumed: uint
  }
)

;; Battery storage
(define-map batteries
  { battery-id: uint }
  {
    owner: principal,
    capacity: uint,
    current-charge: uint,
    charge-rate: uint,
    discharge-rate: uint,
    cycles: uint,
    is-active: bool,
    location: (string-ascii 100)
  }
)

;; P2P energy trades
(define-map energy-trades
  { trade-id: uint }
  {
    seller: uint,
    buyer: uint,
    amount: uint,
    price-per-wh: uint,
    total-price: uint,
    timestamp: uint,
    status: (string-ascii 20)
  }
)

;; Public Functions

;; Register as prosumer
(define-public (register-prosumer
    (energy-type (string-ascii 20))
    (capacity uint)
    (location (string-ascii 100)))
  (let
    (
      (new-prosumer-id (+ (var-get prosumer-counter) u1))
    )
    (asserts! (is-none (map-get? principal-to-prosumer { owner: tx-sender })) err-already-registered)
    (asserts! (> capacity u0) err-invalid-amount)
    
    (map-set prosumers
      { prosumer-id: new-prosumer-id }
      {
        owner: tx-sender,
        energy-type: energy-type,
        capacity: capacity,
        location: location,
        registered-at: stacks-block-height,
        is-active: true,
        total-generated: u0,
        total-consumed: u0
      }
    )
    
    (map-set principal-to-prosumer
      { owner: tx-sender }
      { prosumer-id: new-prosumer-id }
    )
    
    (map-set energy-balances
      { prosumer-id: new-prosumer-id }
      {
        available: u0,
        reserved: u0,
        consumed: u0
      }
    )
    
    (var-set prosumer-counter new-prosumer-id)
    (ok new-prosumer-id)
  )
)

;; Record energy generation
(define-public (record-generation
    (amount uint)
    (forecast uint)
    (weather-factor uint))
  (let
    (
      (prosumer-data (unwrap! (map-get? principal-to-prosumer { owner: tx-sender }) err-not-found))
      (prosumer-id (get prosumer-id prosumer-data))
      (prosumer (unwrap! (map-get? prosumers { prosumer-id: prosumer-id }) err-not-found))
      (balance (unwrap! (map-get? energy-balances { prosumer-id: prosumer-id }) err-not-found))
      (new-record-id (+ (var-get generation-record-counter) u1))
    )
    (asserts! (get is-active prosumer) err-unauthorized)
    (asserts! (> amount u0) err-invalid-amount)
    
    ;; Record generation
    (map-set generation-records
      { record-id: new-record-id }
      {
        prosumer-id: prosumer-id,
        amount: amount,
        timestamp: stacks-block-height,
        forecast: forecast,
        actual: amount,
        weather-factor: weather-factor
      }
    )
    
    ;; Update energy balance
    (map-set energy-balances
      { prosumer-id: prosumer-id }
      (merge balance { available: (+ (get available balance) amount) })
    )
    
    ;; Update prosumer stats
    (map-set prosumers
      { prosumer-id: prosumer-id }
      (merge prosumer { total-generated: (+ (get total-generated prosumer) amount) })
    )
    
    (var-set generation-record-counter new-record-id)
    (ok new-record-id)
  )
)

;; Register battery storage
(define-public (register-battery
    (capacity uint)
    (charge-rate uint)
    (discharge-rate uint)
    (location (string-ascii 100)))
  (let
    (
      (new-battery-id (+ (var-get battery-counter) u1))
    )
    (asserts! (> capacity u0) err-invalid-amount)
    (asserts! (> charge-rate u0) err-invalid-amount)
    (asserts! (> discharge-rate u0) err-invalid-amount)
    
    (map-set batteries
      { battery-id: new-battery-id }
      {
        owner: tx-sender,
        capacity: capacity,
        current-charge: u0,
        charge-rate: charge-rate,
        discharge-rate: discharge-rate,
        cycles: u0,
        is-active: true,
        location: location
      }
    )
    
    (var-set battery-counter new-battery-id)
    (ok new-battery-id)
  )
)

;; Charge battery
(define-public (charge-battery (battery-id uint) (amount uint))
  (let
    (
      (battery (unwrap! (map-get? batteries { battery-id: battery-id }) err-not-found))
      (prosumer-data (unwrap! (map-get? principal-to-prosumer { owner: tx-sender }) err-not-found))
      (prosumer-id (get prosumer-id prosumer-data))
      (balance (unwrap! (map-get? energy-balances { prosumer-id: prosumer-id }) err-not-found))
      (new-charge (+ (get current-charge battery) amount))
    )
    (asserts! (get is-active battery) err-unauthorized)
    (asserts! (>= (get available balance) amount) err-insufficient-balance)
    (asserts! (<= new-charge (get capacity battery)) err-battery-full)
    (asserts! (> amount u0) err-invalid-amount)
    
    ;; Update battery charge
    (map-set batteries
      { battery-id: battery-id }
      (merge battery
        {
          current-charge: new-charge,
          cycles: (+ (get cycles battery) u1)
        }
      )
    )
    
    ;; Deduct from prosumer balance
    (map-set energy-balances
      { prosumer-id: prosumer-id }
      (merge balance { available: (- (get available balance) amount) })
    )
    
    (ok true)
  )
)

;; Discharge battery
(define-public (discharge-battery (battery-id uint) (amount uint))
  (let
    (
      (battery (unwrap! (map-get? batteries { battery-id: battery-id }) err-not-found))
      (prosumer-data (unwrap! (map-get? principal-to-prosumer { owner: tx-sender }) err-not-found))
      (prosumer-id (get prosumer-id prosumer-data))
      (balance (unwrap! (map-get? energy-balances { prosumer-id: prosumer-id }) err-not-found))
    )
    (asserts! (is-eq (get owner battery) tx-sender) err-unauthorized)
    (asserts! (get is-active battery) err-unauthorized)
    (asserts! (>= (get current-charge battery) amount) err-battery-empty)
    (asserts! (> amount u0) err-invalid-amount)
    
    ;; Update battery charge
    (map-set batteries
      { battery-id: battery-id }
      (merge battery { current-charge: (- (get current-charge battery) amount) })
    )
    
    ;; Add to prosumer balance
    (map-set energy-balances
      { prosumer-id: prosumer-id }
      (merge balance { available: (+ (get available balance) amount) })
    )
    
    (ok true)
  )
)

;; Create P2P energy trade
(define-public (create-trade
    (buyer-prosumer-id uint)
    (amount uint)
    (price-per-wh uint))
  (let
    (
      (seller-data (unwrap! (map-get? principal-to-prosumer { owner: tx-sender }) err-not-found))
      (seller-id (get prosumer-id seller-data))
      (seller-balance (unwrap! (map-get? energy-balances { prosumer-id: seller-id }) err-not-found))
      (buyer (unwrap! (map-get? prosumers { prosumer-id: buyer-prosumer-id }) err-not-found))
      (new-trade-id (+ (var-get trade-counter) u1))
      (total-price (* amount price-per-wh))
    )
    (asserts! (not (is-eq seller-id buyer-prosumer-id)) err-invalid-trade)
    (asserts! (>= amount min-trade-amount) err-invalid-amount)
    (asserts! (>= (get available seller-balance) amount) err-insufficient-balance)
    (asserts! (get is-active buyer) err-not-found)
    
    ;; Reserve seller's energy
    (map-set energy-balances
      { prosumer-id: seller-id }
      (merge seller-balance
        {
          available: (- (get available seller-balance) amount),
          reserved: (+ (get reserved seller-balance) amount)
        }
      )
    )
    
    ;; Create trade record
    (map-set energy-trades
      { trade-id: new-trade-id }
      {
        seller: seller-id,
        buyer: buyer-prosumer-id,
        amount: amount,
        price-per-wh: price-per-wh,
        total-price: total-price,
        timestamp: stacks-block-height,
        status: "pending"
      }
    )
    
    (var-set trade-counter new-trade-id)
    (ok new-trade-id)
  )
)

;; Complete energy trade
(define-public (complete-trade (trade-id uint))
  (let
    (
      (trade (unwrap! (map-get? energy-trades { trade-id: trade-id }) err-not-found))
      (buyer-data (unwrap! (map-get? principal-to-prosumer { owner: tx-sender }) err-not-found))
      (buyer-id (get prosumer-id buyer-data))
      (seller-balance (unwrap! (map-get? energy-balances { prosumer-id: (get seller trade) }) err-not-found))
      (buyer-balance (unwrap! (map-get? energy-balances { prosumer-id: buyer-id }) err-not-found))
      (buyer-prosumer (unwrap! (map-get? prosumers { prosumer-id: buyer-id }) err-not-found))
      (seller-prosumer (unwrap! (map-get? prosumers { prosumer-id: (get seller trade) }) err-not-found))
    )
    (asserts! (is-eq buyer-id (get buyer trade)) err-unauthorized)
    (asserts! (is-eq (get status trade) "pending") err-invalid-trade)
    
    ;; Transfer energy from seller to buyer
    (map-set energy-balances
      { prosumer-id: (get seller trade) }
      (merge seller-balance { reserved: (- (get reserved seller-balance) (get amount trade)) })
    )
    
    (map-set energy-balances
      { prosumer-id: buyer-id }
      (merge buyer-balance { available: (+ (get available buyer-balance) (get amount trade)) })
    )
    
    ;; Update consumption stats
    (map-set prosumers
      { prosumer-id: buyer-id }
      (merge buyer-prosumer { total-consumed: (+ (get total-consumed buyer-prosumer) (get amount trade)) })
    )
    
    ;; Mark trade as completed
    (map-set energy-trades
      { trade-id: trade-id }
      (merge trade { status: "completed" })
    )
    
    ;; Update global counter
    (var-set total-energy-traded (+ (var-get total-energy-traded) (get amount trade)))
    
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-prosumer (prosumer-id uint))
  (map-get? prosumers { prosumer-id: prosumer-id })
)

(define-read-only (get-prosumer-by-principal (owner principal))
  (match (map-get? principal-to-prosumer { owner: owner })
    data (map-get? prosumers { prosumer-id: (get prosumer-id data) })
    none
  )
)

(define-read-only (get-energy-balance (prosumer-id uint))
  (map-get? energy-balances { prosumer-id: prosumer-id })
)

(define-read-only (get-battery (battery-id uint))
  (map-get? batteries { battery-id: battery-id })
)

(define-read-only (get-trade (trade-id uint))
  (map-get? energy-trades { trade-id: trade-id })
)

(define-read-only (get-generation-record (record-id uint))
  (map-get? generation-records { record-id: record-id })
)

(define-read-only (get-total-energy-traded)
  (ok (var-get total-energy-traded))
)

(define-read-only (get-prosumer-count)
  (ok (var-get prosumer-counter))
)

(define-read-only (get-battery-count)
  (ok (var-get battery-counter))
)

(define-read-only (get-trade-count)
  (ok (var-get trade-counter))
)

;; title: grid-balancer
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

