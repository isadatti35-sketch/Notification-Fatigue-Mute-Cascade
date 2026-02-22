;; title: critical-alert-boy-who-cried-wolf
;; version: 1.0.0
;; summary: Monitors critical alerts and tracks false positive rates to identify alert fatigue
;; description: This contract logs critical alerts, monitors acknowledgment patterns, tracks false positives,
;;              and identifies alert types that have lost credibility due to repeated false alarms.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-invalid-input (err u202))
(define-constant err-already-resolved (err u203))
(define-constant err-unauthorized (err u204))
(define-constant err-invalid-severity (err u205))

;; Alert severity levels
(define-constant severity-critical u5)
(define-constant severity-high u4)
(define-constant severity-medium u3)
(define-constant severity-low u2)
(define-constant severity-info u1)

;; Credibility thresholds
(define-constant min-credibility-score u0)
(define-constant max-credibility-score u100)
(define-constant credibility-warning-threshold u40)
(define-constant high-false-positive-rate u60)

;; Data Variables
(define-data-var total-alerts uint u0)
(define-data-var total-false-positives uint u0)
(define-data-var total-acknowledged uint u0)
(define-data-var last-alert-id uint u0)

;; Data Maps

;; Alert records: comprehensive tracking of each alert
(define-map alerts
  { alert-id: uint }
  {
    alert-type: (string-ascii 50),
    severity: uint,
    description: (string-ascii 300),
    triggered-at: uint,
    triggered-by: principal,
    acknowledged: bool,
    acknowledged-by: (optional principal),
    acknowledged-at: (optional uint),
    resolved: bool,
    resolution-time: (optional uint),
    was-false-positive: bool,
    resolution-notes: (optional (string-ascii 200))
  }
)

;; Alert type tracking: statistics per alert type
(define-map alert-type-stats
  { alert-type: (string-ascii 50) }
  {
    total-triggered: uint,
    total-false-positives: uint,
    total-acknowledged: uint,
    total-ignored: uint,
    average-response-time: uint,
    credibility-score: uint,
    last-triggered: uint
  }
)

;; Team member response tracking
(define-map team-member-stats
  { member: principal }
  {
    alerts-acknowledged: uint,
    alerts-ignored: uint,
    false-positives-identified: uint,
    average-response-time: uint,
    last-activity: uint
  }
)

;; Alert acknowledgment history
(define-map acknowledgments
  { ack-id: uint }
  {
    alert-id: uint,
    acknowledged-by: principal,
    timestamp: uint,
    response-time-blocks: uint,
    notes: (string-ascii 200)
  }
)

;; Muted alert types
(define-map muted-alert-types
  { alert-type: (string-ascii 50) }
  {
    muted-by: principal,
    muted-at: uint,
    reason: (string-ascii 200),
    mute-until: uint
  }
)

;; Public Functions

;; Trigger a new critical alert
(define-public (trigger-alert (alert-id uint) (alert-type (string-ascii 50)) (severity uint) (description (string-ascii 300)))
  (let
    (
      (type-stats (default-to
        { total-triggered: u0, total-false-positives: u0, total-acknowledged: u0, total-ignored: u0, average-response-time: u0, credibility-score: u100, last-triggered: u0 }
        (map-get? alert-type-stats { alert-type: alert-type })
      ))
    )
    ;; Validate severity level
    (asserts! (and (>= severity severity-info) (<= severity severity-critical)) err-invalid-severity)
    
    ;; Create alert record
    (map-set alerts
      { alert-id: alert-id }
      {
        alert-type: alert-type,
        severity: severity,
        description: description,
        triggered-at: stacks-block-height,
        triggered-by: tx-sender,
        acknowledged: false,
        acknowledged-by: none,
        acknowledged-at: none,
        resolved: false,
        resolution-time: none,
        was-false-positive: false,
        resolution-notes: none
      }
    )
    
    ;; Update alert type statistics
    (map-set alert-type-stats
      { alert-type: alert-type }
      {
        total-triggered: (+ (get total-triggered type-stats) u1),
        total-false-positives: (get total-false-positives type-stats),
        total-acknowledged: (get total-acknowledged type-stats),
        total-ignored: (get total-ignored type-stats),
        average-response-time: (get average-response-time type-stats),
        credibility-score: (get credibility-score type-stats),
        last-triggered: stacks-block-height
      }
    )
    
    ;; Update global counters
    (var-set total-alerts (+ (var-get total-alerts) u1))
    (var-set last-alert-id alert-id)
    (ok alert-id)
  )
)

;; Acknowledge an alert
(define-public (acknowledge-alert (alert-id uint) (notes (string-ascii 200)))
  (let
    (
      (alert (unwrap! (map-get? alerts { alert-id: alert-id }) err-not-found))
      (ack-id (+ (var-get last-alert-id) u1))
      (response-time (if (> stacks-block-height (get triggered-at alert)) (- stacks-block-height (get triggered-at alert)) u0))
      (type-stats (unwrap! (map-get? alert-type-stats { alert-type: (get alert-type alert) }) err-not-found))
      (member-stats (default-to
        { alerts-acknowledged: u0, alerts-ignored: u0, false-positives-identified: u0, average-response-time: u0, last-activity: u0 }
        (map-get? team-member-stats { member: tx-sender })
      ))
    )
    ;; Update alert status
    (map-set alerts
      { alert-id: alert-id }
      (merge alert {
        acknowledged: true,
        acknowledged-by: (some tx-sender),
        acknowledged-at: (some stacks-block-height)
      })
    )
    
    ;; Record acknowledgment
    (map-set acknowledgments
      { ack-id: ack-id }
      {
        alert-id: alert-id,
        acknowledged-by: tx-sender,
        timestamp: stacks-block-height,
        response-time-blocks: response-time,
        notes: notes
      }
    )
    
    ;; Update alert type stats
    (map-set alert-type-stats
      { alert-type: (get alert-type alert) }
      (merge type-stats {
        total-acknowledged: (+ (get total-acknowledged type-stats) u1),
        average-response-time: (calculate-new-average (get average-response-time type-stats) (get total-acknowledged type-stats) response-time)
      })
    )
    
    ;; Update team member stats
    (map-set team-member-stats
      { member: tx-sender }
      {
        alerts-acknowledged: (+ (get alerts-acknowledged member-stats) u1),
        alerts-ignored: (get alerts-ignored member-stats),
        false-positives-identified: (get false-positives-identified member-stats),
        average-response-time: (calculate-new-average (get average-response-time member-stats) (get alerts-acknowledged member-stats) response-time),
        last-activity: stacks-block-height
      }
    )
    
    (var-set total-acknowledged (+ (var-get total-acknowledged) u1))
    (ok ack-id)
  )
)

;; Resolve alert and mark if it was a false positive
(define-public (resolve-alert (alert-id uint) (was-false-positive bool) (resolution-notes (string-ascii 200)))
  (let
    (
      (alert (unwrap! (map-get? alerts { alert-id: alert-id }) err-not-found))
      (type-stats (unwrap! (map-get? alert-type-stats { alert-type: (get alert-type alert) }) err-not-found))
      (member-stats (default-to
        { alerts-acknowledged: u0, alerts-ignored: u0, false-positives-identified: u0, average-response-time: u0, last-activity: u0 }
        (map-get? team-member-stats { member: tx-sender })
      ))
    )
    (asserts! (not (get resolved alert)) err-already-resolved)
    
    ;; Update alert resolution
    (map-set alerts
      { alert-id: alert-id }
      (merge alert {
        resolved: true,
        resolution-time: (some stacks-block-height),
        was-false-positive: was-false-positive,
        resolution-notes: (some resolution-notes)
      })
    )
    
    ;; Update false positive counters
    (if was-false-positive
      (begin
        (var-set total-false-positives (+ (var-get total-false-positives) u1))
        (map-set alert-type-stats
          { alert-type: (get alert-type alert) }
          (merge type-stats {
            total-false-positives: (+ (get total-false-positives type-stats) u1),
            credibility-score: (calculate-credibility-score
              (+ (get total-triggered type-stats) u1)
              (+ (get total-false-positives type-stats) u1)
            )
          })
        )
        (map-set team-member-stats
          { member: tx-sender }
          (merge member-stats {
            false-positives-identified: (+ (get false-positives-identified member-stats) u1),
            last-activity: stacks-block-height
          })
        )
      )
      true
    )
    (ok true)
  )
)

;; Mute a specific alert type
(define-public (mute-alert-type (alert-type (string-ascii 50)) (reason (string-ascii 200)) (duration-blocks uint))
  (begin
    (map-set muted-alert-types
      { alert-type: alert-type }
      {
        muted-by: tx-sender,
        muted-at: stacks-block-height,
        reason: reason,
        mute-until: (+ stacks-block-height duration-blocks)
      }
    )
    (ok true)
  )
)

;; Unmute a specific alert type
(define-public (unmute-alert-type (alert-type (string-ascii 50)))
  (begin
    (map-delete muted-alert-types { alert-type: alert-type })
    (ok true)
  )
)

;; Read-only Functions

;; Get alert details
(define-read-only (get-alert (alert-id uint))
  (map-get? alerts { alert-id: alert-id })
)

;; Get alert type statistics
(define-read-only (get-alert-type-stats (alert-type (string-ascii 50)))
  (map-get? alert-type-stats { alert-type: alert-type })
)

;; Get team member statistics
(define-read-only (get-team-member-stats (member principal))
  (map-get? team-member-stats { member: member })
)

;; Get acknowledgment record
(define-read-only (get-acknowledgment (ack-id uint))
  (map-get? acknowledgments { ack-id: ack-id })
)

;; Check if alert type is muted
(define-read-only (is-alert-type-muted (alert-type (string-ascii 50)))
  (match (map-get? muted-alert-types { alert-type: alert-type })
    mute-info (ok (>= (get mute-until mute-info) stacks-block-height))
    (ok false)
  )
)

;; Get global statistics
(define-read-only (get-global-stats)
  (ok {
    total-alerts: (var-get total-alerts),
    total-false-positives: (var-get total-false-positives),
    total-acknowledged: (var-get total-acknowledged),
    false-positive-rate: (if (> (var-get total-alerts) u0)
      (/ (* (var-get total-false-positives) u100) (var-get total-alerts))
      u0
    ),
    acknowledgment-rate: (if (> (var-get total-alerts) u0)
      (/ (* (var-get total-acknowledged) u100) (var-get total-alerts))
      u0
    )
  })
)

;; Check if alert type has lost credibility
(define-read-only (has-lost-credibility (alert-type (string-ascii 50)))
  (match (map-get? alert-type-stats { alert-type: alert-type })
    stats (ok (<= (get credibility-score stats) credibility-warning-threshold))
    (ok false)
  )
)

;; Private Functions

;; Calculate credibility score based on false positive rate
(define-private (calculate-credibility-score (total uint) (false-positives uint))
  (if (> total u0)
    (let
      (
        (fp-rate (/ (* false-positives u100) total))
        (credibility (if (>= fp-rate u100) u0 (- u100 fp-rate)))
      )
      credibility
    )
    max-credibility-score
  )
)

;; Calculate new average incorporating a new value
(define-private (calculate-new-average (current-avg uint) (count uint) (new-value uint))
  (if (> count u0)
    (/ (+ (* current-avg count) new-value) (+ count u1))
    new-value
  )
)

