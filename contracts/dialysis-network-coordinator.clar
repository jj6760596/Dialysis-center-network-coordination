;; title: dialysis-network-coordinator
;; version: 1.0.0
;; summary: Coordinate multi-facility dialysis access and treatment records
;; description: Smart contract managing patient treatment records, facility coordination,
;;              appointment scheduling, and protocol synchronization across dialysis centers

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-params (err u104))
(define-constant err-facility-not-active (err u105))
(define-constant err-patient-not-registered (err u106))
(define-constant err-no-access (err u107))
(define-constant err-appointment-conflict (err u108))

;; Data Variables
(define-data-var patient-count uint u0)
(define-data-var facility-count uint u0)
(define-data-var treatment-count uint u0)
(define-data-var appointment-count uint u0)

;; Data Maps

;; Patient registry with enrollment status
(define-map patients
  principal
  {
    patient-id: uint,
    enrolled-at: uint,
    primary-facility: (optional principal),
    active: bool,
    total-treatments: uint
  }
)

;; Facility registry with verification status
(define-map facilities
  principal
  {
    facility-id: uint,
    name: (string-ascii 100),
    registered-at: uint,
    active: bool,
    total-patients: uint,
    total-treatments: uint
  }
)

;; Patient access control - which facilities can access patient data
(define-map patient-facility-access
  { patient: principal, facility: principal }
  {
    granted-at: uint,
    granted-by: principal,
    access-level: (string-ascii 20),
    active: bool
  }
)

;; Treatment records for each patient
(define-map treatment-records
  uint
  {
    treatment-id: uint,
    patient: principal,
    facility: principal,
    treatment-date: uint,
    duration-minutes: uint,
    blood-flow-rate: uint,
    dialysate-flow-rate: uint,
    ultrafiltration-volume: uint,
    pre-weight: uint,
    post-weight: uint,
    notes: (string-ascii 200)
  }
)

;; Patient-specific treatment protocols
(define-map treatment-protocols
  principal
  {
    protocol-version: uint,
    updated-at: uint,
    updated-by: principal,
    frequency-per-week: uint,
    session-duration: uint,
    blood-flow-rate: uint,
    dialysate-flow-rate: uint,
    anticoagulation: (string-ascii 50),
    special-instructions: (string-ascii 200)
  }
)

;; Appointment scheduling
(define-map appointments
  uint
  {
    appointment-id: uint,
    patient: principal,
    facility: principal,
    scheduled-date: uint,
    scheduled-time: uint,
    duration-minutes: uint,
    status: (string-ascii 20),
    created-at: uint
  }
)

;; Track appointments by patient for conflict detection
(define-map patient-appointments
  { patient: principal, date: uint }
  { appointment-id: uint, facility: principal }
)

;; Care continuity metrics
(define-map patient-metrics
  principal
  {
    last-treatment-date: uint,
    total-treatments: uint,
    missed-appointments: uint,
    average-adherence: uint,
    active-facilities: uint
  }
)

;; Public Functions

;; Register a new patient in the network
(define-public (register-patient (primary-facility (optional principal)))
  (let
    (
      (patient tx-sender)
      (current-count (var-get patient-count))
      (new-patient-id (+ current-count u1))
    )
    (asserts! (is-none (map-get? patients patient)) err-already-exists)
    
    ;; Verify primary facility is active if provided
    (if (is-some primary-facility)
      (begin
        (asserts! 
          (match (map-get? facilities (unwrap-panic primary-facility))
            facility-data (get active facility-data)
            false
          )
          err-facility-not-active
        )
        true
      )
      true
    )
    
    (map-set patients patient {
      patient-id: new-patient-id,
      enrolled-at: block-height,
      primary-facility: primary-facility,
      active: true,
      total-treatments: u0
    })
    
    (map-set patient-metrics patient {
      last-treatment-date: u0,
      total-treatments: u0,
      missed-appointments: u0,
      average-adherence: u100,
      active-facilities: u0
    })
    
    (var-set patient-count new-patient-id)
    (ok new-patient-id)
  )
)

;; Register a dialysis facility in the network
(define-public (register-facility (name (string-ascii 100)))
  (let
    (
      (facility tx-sender)
      (current-count (var-get facility-count))
      (new-facility-id (+ current-count u1))
    )
    (asserts! (is-none (map-get? facilities facility)) err-already-exists)
    (asserts! (> (len name) u0) err-invalid-params)
    
    (map-set facilities facility {
      facility-id: new-facility-id,
      name: name,
      registered-at: block-height,
      active: true,
      total-patients: u0,
      total-treatments: u0
    })
    
    (var-set facility-count new-facility-id)
    (ok new-facility-id)
  )
)

;; Grant a facility access to patient records
(define-public (grant-facility-access (facility principal) (access-level (string-ascii 20)))
  (let
    (
      (patient tx-sender)
    )
    (asserts! (is-some (map-get? patients patient)) err-patient-not-registered)
    (asserts! (is-some (map-get? facilities facility)) err-not-found)
    
    (asserts!
      (match (map-get? facilities facility)
        facility-data (get active facility-data)
        false
      )
      err-facility-not-active
    )
    
    (map-set patient-facility-access
      { patient: patient, facility: facility }
      {
        granted-at: block-height,
        granted-by: patient,
        access-level: access-level,
        active: true
      }
    )
    
    (ok true)
  )
)

;; Revoke facility access to patient records
(define-public (revoke-facility-access (facility principal))
  (let
    (
      (patient tx-sender)
      (access-key { patient: patient, facility: facility })
    )
    (asserts! (is-some (map-get? patient-facility-access access-key)) err-not-found)
    
    (match (map-get? patient-facility-access access-key)
      access-data
        (begin
          (map-set patient-facility-access access-key
            (merge access-data { active: false })
          )
          (ok true)
        )
      err-not-found
    )
  )
)

;; Record a completed dialysis treatment
(define-public (record-treatment
    (patient principal)
    (duration-minutes uint)
    (blood-flow-rate uint)
    (dialysate-flow-rate uint)
    (ultrafiltration-volume uint)
    (pre-weight uint)
    (post-weight uint)
    (notes (string-ascii 200))
  )
  (let
    (
      (facility tx-sender)
      (current-count (var-get treatment-count))
      (new-treatment-id (+ current-count u1))
      (access-key { patient: patient, facility: facility })
    )
    ;; Verify facility has access to patient
    (asserts! (has-facility-access patient facility) err-no-access)
    
    ;; Verify valid parameters
    (asserts! (> duration-minutes u0) err-invalid-params)
    (asserts! (> blood-flow-rate u0) err-invalid-params)
    
    ;; Record treatment
    (map-set treatment-records new-treatment-id {
      treatment-id: new-treatment-id,
      patient: patient,
      facility: facility,
      treatment-date: block-height,
      duration-minutes: duration-minutes,
      blood-flow-rate: blood-flow-rate,
      dialysate-flow-rate: dialysate-flow-rate,
      ultrafiltration-volume: ultrafiltration-volume,
      pre-weight: pre-weight,
      post-weight: post-weight,
      notes: notes
    })
    
    ;; Update patient record
    (match (map-get? patients patient)
      patient-data
        (map-set patients patient
          (merge patient-data { total-treatments: (+ (get total-treatments patient-data) u1) })
        )
      false
    )
    
    ;; Update facility statistics
    (match (map-get? facilities facility)
      facility-data
        (map-set facilities facility
          (merge facility-data { total-treatments: (+ (get total-treatments facility-data) u1) })
        )
      false
    )
    
    ;; Update patient metrics
    (match (map-get? patient-metrics patient)
      metrics
        (map-set patient-metrics patient
          (merge metrics {
            last-treatment-date: block-height,
            total-treatments: (+ (get total-treatments metrics) u1)
          })
        )
      false
    )
    
    (var-set treatment-count new-treatment-id)
    (ok new-treatment-id)
  )
)

;; Update patient treatment protocol
(define-public (update-protocol
    (patient principal)
    (frequency-per-week uint)
    (session-duration uint)
    (blood-flow-rate uint)
    (dialysate-flow-rate uint)
    (anticoagulation (string-ascii 50))
    (special-instructions (string-ascii 200))
  )
  (let
    (
      (facility tx-sender)
    )
    ;; Verify facility has access
    (asserts! (has-facility-access patient facility) err-no-access)
    
    ;; Validate parameters
    (asserts! (and (>= frequency-per-week u1) (<= frequency-per-week u7)) err-invalid-params)
    (asserts! (> session-duration u0) err-invalid-params)
    
    (match (map-get? treatment-protocols patient)
      existing-protocol
        (map-set treatment-protocols patient {
          protocol-version: (+ (get protocol-version existing-protocol) u1),
          updated-at: block-height,
          updated-by: facility,
          frequency-per-week: frequency-per-week,
          session-duration: session-duration,
          blood-flow-rate: blood-flow-rate,
          dialysate-flow-rate: dialysate-flow-rate,
          anticoagulation: anticoagulation,
          special-instructions: special-instructions
        })
      (map-set treatment-protocols patient {
        protocol-version: u1,
        updated-at: block-height,
        updated-by: facility,
        frequency-per-week: frequency-per-week,
        session-duration: session-duration,
        blood-flow-rate: blood-flow-rate,
        dialysate-flow-rate: dialysate-flow-rate,
        anticoagulation: anticoagulation,
        special-instructions: special-instructions
      })
    )
    
    (ok true)
  )
)

;; Schedule an appointment
(define-public (schedule-appointment
    (patient principal)
    (scheduled-date uint)
    (scheduled-time uint)
    (duration-minutes uint)
  )
  (let
    (
      (facility tx-sender)
      (current-count (var-get appointment-count))
      (new-appointment-id (+ current-count u1))
      (conflict-key { patient: patient, date: scheduled-date })
    )
    ;; Verify facility has access
    (asserts! (has-facility-access patient facility) err-no-access)
    
    ;; Check for appointment conflicts
    (asserts! (is-none (map-get? patient-appointments conflict-key)) err-appointment-conflict)
    
    ;; Validate parameters
    (asserts! (> duration-minutes u0) err-invalid-params)
    (asserts! (>= scheduled-date block-height) err-invalid-params)
    
    ;; Create appointment
    (map-set appointments new-appointment-id {
      appointment-id: new-appointment-id,
      patient: patient,
      facility: facility,
      scheduled-date: scheduled-date,
      scheduled-time: scheduled-time,
      duration-minutes: duration-minutes,
      status: "scheduled",
      created-at: block-height
    })
    
    ;; Track for conflict detection
    (map-set patient-appointments conflict-key {
      appointment-id: new-appointment-id,
      facility: facility
    })
    
    (var-set appointment-count new-appointment-id)
    (ok new-appointment-id)
  )
)

;; Cancel an appointment
(define-public (cancel-appointment (appointment-id uint))
  (match (map-get? appointments appointment-id)
    appointment
      (begin
        (asserts!
          (or
            (is-eq tx-sender (get patient appointment))
            (is-eq tx-sender (get facility appointment))
          )
          err-unauthorized
        )
        
        (map-set appointments appointment-id
          (merge appointment { status: "cancelled" })
        )
        
        (ok true)
      )
    err-not-found
  )
)

;; Read-only Functions

;; Get patient information
(define-read-only (get-patient (patient principal))
  (ok (map-get? patients patient))
)

;; Get facility information
(define-read-only (get-facility (facility principal))
  (ok (map-get? facilities facility))
)

;; Get treatment record
(define-read-only (get-treatment (treatment-id uint))
  (ok (map-get? treatment-records treatment-id))
)

;; Get patient treatment protocol
(define-read-only (get-patient-protocol (patient principal))
  (ok (map-get? treatment-protocols patient))
)

;; Get appointment details
(define-read-only (get-appointment (appointment-id uint))
  (ok (map-get? appointments appointment-id))
)

;; Get patient metrics
(define-read-only (get-patient-metrics (patient principal))
  (ok (map-get? patient-metrics patient))
)

;; Check if facility has access to patient
(define-read-only (check-facility-access (patient principal) (facility principal))
  (ok (has-facility-access patient facility))
)

;; Get network statistics
(define-read-only (get-network-stats)
  (ok {
    total-patients: (var-get patient-count),
    total-facilities: (var-get facility-count),
    total-treatments: (var-get treatment-count),
    total-appointments: (var-get appointment-count)
  })
)

;; Private Functions

;; Check if facility has active access to patient records
(define-private (has-facility-access (patient principal) (facility principal))
  (match (map-get? patient-facility-access { patient: patient, facility: facility })
    access-data (get active access-data)
    false
  )
)

