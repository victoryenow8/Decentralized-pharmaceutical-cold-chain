;; Temperature Compliance Monitor Contract
;; Tracks temperature continuously, alerts on deviations, records all data,
;; triggers automatic compensation, and generates compliance reports

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-not-found (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-data (err u104))
(define-constant err-shipment-completed (err u105))
(define-constant err-threshold-violated (err u106))
(define-constant err-sensor-inactive (err u107))
(define-constant err-insufficient-funds (err u108))

;; Data Variables
(define-data-var shipment-counter uint u0)
(define-data-var sensor-counter uint u0)
(define-data-var reading-counter uint u0)
(define-data-var deviation-counter uint u0)
(define-data-var compensation-pool uint u0)

;; Data Maps
(define-map shipments
  { shipment-id: uint }
  {
    owner: principal,
    product-name: (string-ascii 100),
    product-type: (string-ascii 50),
    origin: (string-ascii 100),
    destination: (string-ascii 100),
    min-temp: int,
    max-temp: int,
    value: uint,
    status: (string-ascii 20),
    created-at: uint,
    completed-at: uint,
    total-deviations: uint,
    compensation-paid: uint
  }
)

(define-map sensors
  { sensor-id: uint }
  {
    shipment-id: uint,
    sensor-address: (string-ascii 100),
    location: (string-ascii 100),
    active: bool,
    last-reading: int,
    last-reading-time: uint,
    registered-at: uint
  }
)

(define-map temperature-readings
  { reading-id: uint }
  {
    shipment-id: uint,
    sensor-id: uint,
    temperature: int,
    timestamp: uint,
    latitude: (string-ascii 50),
    longitude: (string-ascii 50),
    in-compliance: bool
  }
)

(define-map deviations
  { deviation-id: uint }
  {
    shipment-id: uint,
    sensor-id: uint,
    reading-id: uint,
    temperature: int,
    threshold-type: (string-ascii 10),
    deviation-amount: int,
    detected-at: uint,
    compensation-amount: uint,
    compensated: bool
  }
)

(define-map stakeholders
  { stakeholder: principal }
  {
    role: (string-ascii 50),
    authorized: bool,
    added-at: uint
  }
)

(define-map shipment-compliance
  { shipment-id: uint }
  {
    total-readings: uint,
    compliant-readings: uint,
    compliance-percentage: uint,
    report-generated: bool
  }
)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-authorized (user principal))
  (or (is-contract-owner)
      (default-to false (get authorized (map-get? stakeholders { stakeholder: user }))))
)

(define-private (calculate-compensation (shipment-value uint) (deviation-severity int))
  (let
    (
      (severity-abs (if (< deviation-severity 0) (* deviation-severity -1) deviation-severity))
      (percentage (if (>= severity-abs 10) u20
                   (if (>= severity-abs 5) u10 u5)))
    )
    (/ (* shipment-value percentage) u100)
  )
)

;; Public Functions - Administrative
(define-public (register-shipment
  (product-name (string-ascii 100))
  (product-type (string-ascii 50))
  (origin (string-ascii 100))
  (destination (string-ascii 100))
  (min-temp int)
  (max-temp int)
  (value uint)
)
  (let
    (
      (shipment-id (+ (var-get shipment-counter) u1))
    )
    (asserts! (> value u0) err-invalid-data)
    (asserts! (< min-temp max-temp) err-invalid-data)
    
    (map-set shipments
      { shipment-id: shipment-id }
      {
        owner: tx-sender,
        product-name: product-name,
        product-type: product-type,
        origin: origin,
        destination: destination,
        min-temp: min-temp,
        max-temp: max-temp,
        value: value,
        status: "in-transit",
        created-at: block-height,
        completed-at: u0,
        total-deviations: u0,
        compensation-paid: u0
      }
    )
    
    (map-set shipment-compliance
      { shipment-id: shipment-id }
      {
        total-readings: u0,
        compliant-readings: u0,
        compliance-percentage: u100,
        report-generated: false
      }
    )
    
    (var-set shipment-counter shipment-id)
    (ok shipment-id)
  )
)

(define-public (add-authorized-sensor
  (shipment-id uint)
  (sensor-address (string-ascii 100))
  (location (string-ascii 100))
)
  (let
    (
      (sensor-id (+ (var-get sensor-counter) u1))
      (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner shipment)) err-not-authorized)
    (asserts! (not (is-eq (get status shipment) "completed")) err-shipment-completed)
    
    (map-set sensors
      { sensor-id: sensor-id }
      {
        shipment-id: shipment-id,
        sensor-address: sensor-address,
        location: location,
        active: true,
        last-reading: 0,
        last-reading-time: u0,
        registered-at: block-height
      }
    )
    
    (var-set sensor-counter sensor-id)
    (ok sensor-id)
  )
)

(define-public (add-stakeholder (stakeholder principal) (role (string-ascii 50)))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (is-none (map-get? stakeholders { stakeholder: stakeholder })) err-already-exists)
    
    (ok (map-set stakeholders
      { stakeholder: stakeholder }
      {
        role: role,
        authorized: true,
        added-at: block-height
      }
    ))
  )
)

;; Public Functions - Operations
(define-public (record-temperature
  (sensor-id uint)
  (temperature int)
  (latitude (string-ascii 50))
  (longitude (string-ascii 50))
)
  (let
    (
      (sensor (unwrap! (map-get? sensors { sensor-id: sensor-id }) err-not-found))
      (shipment (unwrap! (map-get? shipments { shipment-id: (get shipment-id sensor) }) err-not-found))
      (reading-id (+ (var-get reading-counter) u1))
      (in-compliance (and (>= temperature (get min-temp shipment))
                          (<= temperature (get max-temp shipment))))
      (compliance-data (unwrap! (map-get? shipment-compliance { shipment-id: (get shipment-id sensor) }) err-not-found))
    )
    (asserts! (get active sensor) err-sensor-inactive)
    (asserts! (not (is-eq (get status shipment) "completed")) err-shipment-completed)
    
    (map-set temperature-readings
      { reading-id: reading-id }
      {
        shipment-id: (get shipment-id sensor),
        sensor-id: sensor-id,
        temperature: temperature,
        timestamp: block-height,
        latitude: latitude,
        longitude: longitude,
        in-compliance: in-compliance
      }
    )
    
    (map-set sensors
      { sensor-id: sensor-id }
      (merge sensor {
        last-reading: temperature,
        last-reading-time: block-height
      })
    )
    
    (map-set shipment-compliance
      { shipment-id: (get shipment-id sensor) }
      {
        total-readings: (+ (get total-readings compliance-data) u1),
        compliant-readings: (if in-compliance
                              (+ (get compliant-readings compliance-data) u1)
                              (get compliant-readings compliance-data)),
        compliance-percentage: (/ (* (if in-compliance
                                       (+ (get compliant-readings compliance-data) u1)
                                       (get compliant-readings compliance-data)) u100)
                                 (+ (get total-readings compliance-data) u1)),
        report-generated: (get report-generated compliance-data)
      }
    )
    
    (var-set reading-counter reading-id)
    
    (if (not in-compliance)
      (trigger-deviation-alert (get shipment-id sensor) sensor-id reading-id temperature)
      (ok reading-id)
    )
  )
)

(define-public (trigger-deviation-alert
  (shipment-id uint)
  (sensor-id uint)
  (reading-id uint)
  (temperature int)
)
  (let
    (
      (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) err-not-found))
      (deviation-id (+ (var-get deviation-counter) u1))
      (threshold-type (if (< temperature (get min-temp shipment)) "below" "above"))
      (deviation-amount (if (< temperature (get min-temp shipment))
                          (- (get min-temp shipment) temperature)
                          (- temperature (get max-temp shipment))))
      (comp-amount (calculate-compensation (get value shipment) deviation-amount))
    )
    (map-set deviations
      { deviation-id: deviation-id }
      {
        shipment-id: shipment-id,
        sensor-id: sensor-id,
        reading-id: reading-id,
        temperature: temperature,
        threshold-type: threshold-type,
        deviation-amount: deviation-amount,
        detected-at: block-height,
        compensation-amount: comp-amount,
        compensated: false
      }
    )
    
    (map-set shipments
      { shipment-id: shipment-id }
      (merge shipment {
        total-deviations: (+ (get total-deviations shipment) u1)
      })
    )
    
    (var-set deviation-counter deviation-id)
    (ok deviation-id)
  )
)

(define-public (process-compensation (deviation-id uint))
  (let
    (
      (deviation (unwrap! (map-get? deviations { deviation-id: deviation-id }) err-not-found))
      (shipment (unwrap! (map-get? shipments { shipment-id: (get shipment-id deviation) }) err-not-found))
    )
    (asserts! (is-authorized tx-sender) err-not-authorized)
    (asserts! (not (get compensated deviation)) err-already-exists)
    
    (map-set deviations
      { deviation-id: deviation-id }
      (merge deviation { compensated: true })
    )
    
    (map-set shipments
      { shipment-id: (get shipment-id deviation) }
      (merge shipment {
        compensation-paid: (+ (get compensation-paid shipment) (get compensation-amount deviation))
      })
    )
    
    (ok (get compensation-amount deviation))
  )
)

(define-public (complete-shipment (shipment-id uint))
  (let
    (
      (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner shipment)) err-not-authorized)
    (asserts! (not (is-eq (get status shipment) "completed")) err-shipment-completed)
    
    (ok (map-set shipments
      { shipment-id: shipment-id }
      (merge shipment {
        status: "completed",
        completed-at: block-height
      })
    ))
  )
)

;; Read-only Functions
(define-read-only (get-shipment-details (shipment-id uint))
  (map-get? shipments { shipment-id: shipment-id })
)

(define-read-only (get-sensor-status (sensor-id uint))
  (map-get? sensors { sensor-id: sensor-id })
)

(define-read-only (get-temperature-reading (reading-id uint))
  (map-get? temperature-readings { reading-id: reading-id })
)

(define-read-only (get-deviation-details (deviation-id uint))
  (map-get? deviations { deviation-id: deviation-id })
)

(define-read-only (get-compliance-status (shipment-id uint))
  (map-get? shipment-compliance { shipment-id: shipment-id })
)

(define-read-only (get-current-temperature (sensor-id uint))
  (match (map-get? sensors { sensor-id: sensor-id })
    sensor (ok {
      temperature: (get last-reading sensor),
      timestamp: (get last-reading-time sensor)
    })
    err-not-found
  )
)

(define-read-only (is-stakeholder-authorized (stakeholder principal))
  (is-authorized stakeholder)
)

(define-read-only (get-counters)
  (ok {
    shipments: (var-get shipment-counter),
    sensors: (var-get sensor-counter),
    readings: (var-get reading-counter),
    deviations: (var-get deviation-counter)
  })
)


;; title: temperature-compliance-monitor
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

