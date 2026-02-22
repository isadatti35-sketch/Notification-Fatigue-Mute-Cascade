;; title: ci-pipeline-spam-desensitization
;; version: 1.0.0
;; summary: Tracks CI/CD pipeline notification patterns and developer response metrics
;; description: This contract monitors build failures, tracks developer engagement patterns,
;;              and calculates desensitization scores to identify notification fatigue in CI/CD pipelines.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-input (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-unauthorized (err u104))

;; Threshold constants
(define-constant max-desensitization-score u100)
(define-constant critical-fatigue-threshold u75)
(define-constant warning-fatigue-threshold u50)

;; Data Variables
(define-data-var total-builds uint u0)
(define-data-var total-failures uint u0)
(define-data-var total-muted-notifications uint u0)
(define-data-var last-alert-id uint u0)

;; Data Maps

;; Pipeline tracking: maps pipeline-id to pipeline data
(define-map pipelines
  { pipeline-id: uint }
  {
    name: (string-ascii 100),
    owner: principal,
    total-builds: uint,
    failed-builds: uint,
    consecutive-failures: uint,
    last-check-block: uint,
    is-muted: bool,
    desensitization-score: uint,
    created-at: uint
  }
)

;; Build records: maps build-id to build details
(define-map builds
  { build-id: uint }
  {
    pipeline-id: uint,
    status: (string-ascii 20),
    timestamp: uint,
    checked-by: (optional principal),
    check-time: (optional uint),
    failure-reason: (optional (string-ascii 200))
  }
)

;; Developer response tracking
(define-map developer-responses
  { developer: principal, pipeline-id: uint }
  {
    total-notifications: uint,
    checked-notifications: uint,
    ignored-notifications: uint,
    average-response-time: uint,
    last-response-block: uint
  }
)

;; Mute actions tracking
(define-map mute-actions
  { action-id: uint }
  {
    pipeline-id: uint,
    muted-by: principal,
    reason: (string-ascii 200),
    timestamp: uint,
    duration-blocks: uint
  }
)

;; Public Functions

;; Register a new CI/CD pipeline
(define-public (register-pipeline (pipeline-id uint) (name (string-ascii 100)))
  (let
    (
      (existing-pipeline (map-get? pipelines { pipeline-id: pipeline-id }))
    )
    (asserts! (is-none existing-pipeline) err-already-exists)
    (ok (map-set pipelines
      { pipeline-id: pipeline-id }
      {
        name: name,
        owner: tx-sender,
        total-builds: u0,
        failed-builds: u0,
        consecutive-failures: u0,
        last-check-block: stacks-block-height,
        is-muted: false,
        desensitization-score: u0,
        created-at: stacks-block-height
      }
    ))
  )
)

;; Record a build result
(define-public (record-build (build-id uint) (pipeline-id uint) (status (string-ascii 20)) (failure-reason (optional (string-ascii 200))))
  (let
    (
      (pipeline (unwrap! (map-get? pipelines { pipeline-id: pipeline-id }) err-not-found))
      (is-failure (is-eq status "failed"))
      (new-consecutive (if is-failure (+ (get consecutive-failures pipeline) u1) u0))
    )
    ;; Update build record
    (map-set builds
      { build-id: build-id }
      {
        pipeline-id: pipeline-id,
        status: status,
        timestamp: stacks-block-height,
        checked-by: none,
        check-time: none,
        failure-reason: failure-reason
      }
    )
    
    ;; Update pipeline statistics
    (map-set pipelines
      { pipeline-id: pipeline-id }
      {
        name: (get name pipeline),
        owner: (get owner pipeline),
        total-builds: (+ (get total-builds pipeline) u1),
        failed-builds: (if is-failure (+ (get failed-builds pipeline) u1) (get failed-builds pipeline)),
        consecutive-failures: new-consecutive,
        last-check-block: (get last-check-block pipeline),
        is-muted: (get is-muted pipeline),
        desensitization-score: (calculate-desensitization-score pipeline is-failure new-consecutive),
        created-at: (get created-at pipeline)
      }
    )
    
    ;; Update global counters
    (var-set total-builds (+ (var-get total-builds) u1))
    (if is-failure
      (var-set total-failures (+ (var-get total-failures) u1))
      true
    )
    (ok true)
  )
)

;; Record when a developer checks a build
(define-public (record-check (build-id uint) (pipeline-id uint))
  (let
    (
      (build (unwrap! (map-get? builds { build-id: build-id }) err-not-found))
      (pipeline (unwrap! (map-get? pipelines { pipeline-id: pipeline-id }) err-not-found))
      (response-data (default-to
        { total-notifications: u0, checked-notifications: u0, ignored-notifications: u0, average-response-time: u0, last-response-block: u0 }
        (map-get? developer-responses { developer: tx-sender, pipeline-id: pipeline-id })
      ))
      (response-time (if (> stacks-block-height (get timestamp build)) (- stacks-block-height (get timestamp build)) u0))
    )
    ;; Update build with check information
    (map-set builds
      { build-id: build-id }
      (merge build { checked-by: (some tx-sender), check-time: (some stacks-block-height) })
    )
    
    ;; Update developer response tracking
    (map-set developer-responses
      { developer: tx-sender, pipeline-id: pipeline-id }
      {
        total-notifications: (+ (get total-notifications response-data) u1),
        checked-notifications: (+ (get checked-notifications response-data) u1),
        ignored-notifications: (get ignored-notifications response-data),
        average-response-time: (calculate-average-response-time response-data response-time),
        last-response-block: stacks-block-height
      }
    )
    (ok true)
  )
)

;; Mute pipeline notifications
(define-public (mute-pipeline (pipeline-id uint) (reason (string-ascii 200)) (duration-blocks uint))
  (let
    (
      (pipeline (unwrap! (map-get? pipelines { pipeline-id: pipeline-id }) err-not-found))
      (action-id (+ (var-get last-alert-id) u1))
    )
    (asserts! (is-eq tx-sender (get owner pipeline)) err-unauthorized)
    
    ;; Update pipeline mute status
    (map-set pipelines
      { pipeline-id: pipeline-id }
      (merge pipeline { is-muted: true })
    )
    
    ;; Record mute action
    (map-set mute-actions
      { action-id: action-id }
      {
        pipeline-id: pipeline-id,
        muted-by: tx-sender,
        reason: reason,
        timestamp: stacks-block-height,
        duration-blocks: duration-blocks
      }
    )
    
    (var-set last-alert-id action-id)
    (var-set total-muted-notifications (+ (var-get total-muted-notifications) u1))
    (ok action-id)
  )
)

;; Unmute pipeline notifications
(define-public (unmute-pipeline (pipeline-id uint))
  (let
    (
      (pipeline (unwrap! (map-get? pipelines { pipeline-id: pipeline-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner pipeline)) err-unauthorized)
    (map-set pipelines
      { pipeline-id: pipeline-id }
      (merge pipeline { is-muted: false })
    )
    (ok true)
  )
)

;; Read-only Functions

;; Get pipeline information
(define-read-only (get-pipeline (pipeline-id uint))
  (map-get? pipelines { pipeline-id: pipeline-id })
)

;; Get build information
(define-read-only (get-build (build-id uint))
  (map-get? builds { build-id: build-id })
)

;; Get developer response stats
(define-read-only (get-developer-stats (developer principal) (pipeline-id uint))
  (map-get? developer-responses { developer: developer, pipeline-id: pipeline-id })
)

;; Get mute action details
(define-read-only (get-mute-action (action-id uint))
  (map-get? mute-actions { action-id: action-id })
)

;; Get global statistics
(define-read-only (get-global-stats)
  (ok {
    total-builds: (var-get total-builds),
    total-failures: (var-get total-failures),
    total-muted: (var-get total-muted-notifications),
    failure-rate: (if (> (var-get total-builds) u0)
      (/ (* (var-get total-failures) u100) (var-get total-builds))
      u0
    )
  })
)

;; Check if pipeline is showing fatigue signs
(define-read-only (is-pipeline-fatigued (pipeline-id uint))
  (match (map-get? pipelines { pipeline-id: pipeline-id })
    pipeline (ok (>= (get desensitization-score pipeline) warning-fatigue-threshold))
    err-not-found
  )
)

;; Private Functions

;; Helper function for minimum of two values
(define-private (min (a uint) (b uint))
  (if (<= a b) a b)
)

;; Calculate desensitization score based on failure patterns
(define-private (calculate-desensitization-score (pipeline (tuple (name (string-ascii 100)) (owner principal) (total-builds uint) (failed-builds uint) (consecutive-failures uint) (last-check-block uint) (is-muted bool) (desensitization-score uint) (created-at uint))) (is-failure bool) (consecutive uint))
  (let
    (
      (failure-rate (if (> (get total-builds pipeline) u0)
        (/ (* (get failed-builds pipeline) u100) (get total-builds pipeline))
        u0
      ))
      (consecutive-factor (min (* consecutive u10) u50))
      (mute-penalty (if (get is-muted pipeline) u20 u0))
      (score (min (+ failure-rate consecutive-factor mute-penalty) max-desensitization-score))
    )
    score
  )
)

;; Calculate average response time
(define-private (calculate-average-response-time (response-data (tuple (total-notifications uint) (checked-notifications uint) (ignored-notifications uint) (average-response-time uint) (last-response-block uint))) (new-response-time uint))
  (let
    (
      (checked (get checked-notifications response-data))
      (current-avg (get average-response-time response-data))
    )
    (if (> checked u0)
      (/ (+ (* current-avg checked) new-response-time) (+ checked u1))
      new-response-time
    )
  )
)

