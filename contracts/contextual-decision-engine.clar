;; Contextual Decision Engine
;; Makes nuanced moderation decisions with context and intent awareness
;; Handles escalations, appeals, and continuous learning from human feedback

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-decision-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-decision (err u203))
(define-constant err-already-decided (err u204))
(define-constant err-invalid-appeal (err u205))
(define-constant err-appeal-not-found (err u206))

;; Decision action constants
(define-constant action-approve u1)
(define-constant action-flag u2)
(define-constant action-remove u3)
(define-constant action-escalate u4)
(define-constant action-warn u5)

;; Decision confidence levels
(define-constant confidence-low u1)
(define-constant confidence-medium u2)
(define-constant confidence-high u3)
(define-constant confidence-absolute u4)

;; Appeal status constants
(define-constant appeal-pending u1)
(define-constant appeal-reviewing u2)
(define-constant appeal-approved u3)
(define-constant appeal-denied u4)

;; Data Variables
(define-data-var decision-counter uint u0)
(define-data-var appeal-counter uint u0)
(define-data-var escalation-counter uint u0)
(define-data-var learning-samples uint u0)
(define-data-var model-accuracy uint u97)

;; Data Maps
(define-map moderation-decisions
  { decision-id: uint }
  {
    content-id: uint,
    moderator: principal,
    action: uint,
    confidence: uint,
    reasoning: (string-utf8 512),
    context-factors: (string-utf8 256),
    educational: bool,
    decided-at: uint,
    appealed: bool,
    overturned: bool
  }
)

(define-map escalation-queue
  { escalation-id: uint }
  {
    content-id: uint,
    decision-id: uint,
    escalated-by: principal,
    reason: (string-utf8 256),
    ambiguity-score: uint,
    escalated-at: uint,
    resolved: bool,
    assigned-to: (optional principal)
  }
)

(define-map appeal-requests
  { appeal-id: uint }
  {
    decision-id: uint,
    appellant: principal,
    appeal-reason: (string-utf8 512),
    additional-context: (string-utf8 256),
    status: uint,
    submitted-at: uint,
    reviewed-at: (optional uint),
    reviewer: (optional principal),
    outcome: (optional bool)
  }
)

(define-map human-feedback
  { feedback-id: uint }
  {
    decision-id: uint,
    reviewer: principal,
    correct: bool,
    improvement-notes: (string-utf8 256),
    submitted-at: uint,
    applied-to-model: bool
  }
)

(define-map authorized-moderators
  { moderator: principal }
  {
    authorized: bool,
    decisions-made: uint,
    accuracy: uint,
    specialization: (string-ascii 64),
    added-at: uint
  }
)

(define-map content-context-cache
  { content-id: uint }
  {
    historical-violations: uint,
    user-reputation: uint,
    community-reports: uint,
    previous-warnings: uint
  }
)

;; Public Functions

;; Make moderation decision
(define-public (make-decision
  (content-id uint)
  (action uint)
  (confidence uint)
  (reasoning (string-utf8 512))
  (context-factors (string-utf8 256))
  (educational bool))
  (let
    (
      (decision-id (+ (var-get decision-counter) u1))
      (moderator-info (unwrap! (map-get? authorized-moderators { moderator: tx-sender }) err-unauthorized))
    )
    (asserts! (get authorized moderator-info) err-unauthorized)
    (asserts! (or (is-eq action action-approve)
                  (is-eq action action-flag)
                  (is-eq action action-remove)
                  (is-eq action action-escalate)
                  (is-eq action action-warn)) err-invalid-decision)
    (asserts! (or (is-eq confidence confidence-low)
                  (is-eq confidence confidence-medium)
                  (is-eq confidence confidence-high)
                  (is-eq confidence confidence-absolute)) err-invalid-decision)
    
    (map-set moderation-decisions
      { decision-id: decision-id }
      {
        content-id: content-id,
        moderator: tx-sender,
        action: action,
        confidence: confidence,
        reasoning: reasoning,
        context-factors: context-factors,
        educational: educational,
        decided-at: stacks-block-height,
        appealed: false,
        overturned: false
      }
    )
    
    (map-set authorized-moderators
      { moderator: tx-sender }
      (merge moderator-info { decisions-made: (+ (get decisions-made moderator-info) u1) })
    )
    
    (var-set decision-counter decision-id)
    
    ;; Auto-escalate if confidence is low
    (if (is-eq confidence confidence-low)
      (begin
        (unwrap-panic (escalate-to-human content-id decision-id u"Low confidence decision requiring review" u75))
        u0)
      u0
    )
    
    (ok decision-id)
  )
)

;; Escalate content to human review
(define-public (escalate-to-human
  (content-id uint)
  (decision-id uint)
  (reason (string-utf8 256))
  (ambiguity-score uint))
  (let
    (
      (escalation-id (+ (var-get escalation-counter) u1))
    )
    (map-set escalation-queue
      { escalation-id: escalation-id }
      {
        content-id: content-id,
        decision-id: decision-id,
        escalated-by: tx-sender,
        reason: reason,
        ambiguity-score: ambiguity-score,
        escalated-at: stacks-block-height,
        resolved: false,
        assigned-to: none
      }
    )
    
    (var-set escalation-counter escalation-id)
    (ok escalation-id)
  )
)

;; Submit appeal
(define-public (submit-appeal
  (decision-id uint)
  (appeal-reason (string-utf8 512))
  (additional-context (string-utf8 256)))
  (let
    (
      (appeal-id (+ (var-get appeal-counter) u1))
      (decision (unwrap! (map-get? moderation-decisions { decision-id: decision-id }) err-decision-not-found))
    )
    (asserts! (not (get appealed decision)) err-invalid-appeal)
    
    (map-set appeal-requests
      { appeal-id: appeal-id }
      {
        decision-id: decision-id,
        appellant: tx-sender,
        appeal-reason: appeal-reason,
        additional-context: additional-context,
        status: appeal-pending,
        submitted-at: stacks-block-height,
        reviewed-at: none,
        reviewer: none,
        outcome: none
      }
    )
    
    (map-set moderation-decisions
      { decision-id: decision-id }
      (merge decision { appealed: true })
    )
    
    (var-set appeal-counter appeal-id)
    (ok appeal-id)
  )
)

;; Review appeal
(define-public (review-appeal
  (appeal-id uint)
  (approved bool)
  (review-notes (string-utf8 256)))
  (let
    (
      (appeal (unwrap! (map-get? appeal-requests { appeal-id: appeal-id }) err-appeal-not-found))
      (moderator-info (unwrap! (map-get? authorized-moderators { moderator: tx-sender }) err-unauthorized))
      (decision (unwrap! (map-get? moderation-decisions { decision-id: (get decision-id appeal) }) err-decision-not-found))
    )
    (asserts! (get authorized moderator-info) err-unauthorized)
    (asserts! (is-eq (get status appeal) appeal-pending) err-invalid-appeal)
    
    (map-set appeal-requests
      { appeal-id: appeal-id }
      (merge appeal {
        status: (if approved appeal-approved appeal-denied),
        reviewed-at: (some stacks-block-height),
        reviewer: (some tx-sender),
        outcome: (some approved)
      })
    )
    
    (if approved
      (map-set moderation-decisions
        { decision-id: (get decision-id appeal) }
        (merge decision { overturned: true }))
      true
    )
    
    (ok true)
  )
)

;; Submit human feedback for learning
(define-public (submit-feedback
  (decision-id uint)
  (correct bool)
  (improvement-notes (string-utf8 256)))
  (let
    (
      (feedback-id (+ (var-get learning-samples) u1))
      (decision (unwrap! (map-get? moderation-decisions { decision-id: decision-id }) err-decision-not-found))
    )
    (map-set human-feedback
      { feedback-id: feedback-id }
      {
        decision-id: decision-id,
        reviewer: tx-sender,
        correct: correct,
        improvement-notes: improvement-notes,
        submitted-at: stacks-block-height,
        applied-to-model: false
      }
    )
    
    (var-set learning-samples feedback-id)
    (ok feedback-id)
  )
)

;; Add authorized moderator
(define-public (add-moderator (moderator principal) (specialization (string-ascii 64)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-moderators
      { moderator: moderator }
      {
        authorized: true,
        decisions-made: u0,
        accuracy: u97,
        specialization: specialization,
        added-at: stacks-block-height
      }
    )
    (ok true)
  )
)

;; Update content context
(define-public (update-content-context
  (content-id uint)
  (historical-violations uint)
  (user-reputation uint)
  (community-reports uint)
  (previous-warnings uint))
  (begin
    (map-set content-context-cache
      { content-id: content-id }
      {
        historical-violations: historical-violations,
        user-reputation: user-reputation,
        community-reports: community-reports,
        previous-warnings: previous-warnings
      }
    )
    (ok true)
  )
)

;; Assign escalation to reviewer
(define-public (assign-escalation (escalation-id uint) (reviewer principal))
  (let
    (
      (escalation (unwrap! (map-get? escalation-queue { escalation-id: escalation-id }) err-decision-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (get resolved escalation)) err-invalid-decision)
    
    (map-set escalation-queue
      { escalation-id: escalation-id }
      (merge escalation { assigned-to: (some reviewer) })
    )
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-decision (decision-id uint))
  (ok (map-get? moderation-decisions { decision-id: decision-id }))
)

(define-read-only (get-escalation (escalation-id uint))
  (ok (map-get? escalation-queue { escalation-id: escalation-id }))
)

(define-read-only (get-appeal (appeal-id uint))
  (ok (map-get? appeal-requests { appeal-id: appeal-id }))
)

(define-read-only (get-feedback (feedback-id uint))
  (ok (map-get? human-feedback { feedback-id: feedback-id }))
)

(define-read-only (get-moderator-info (moderator principal))
  (ok (map-get? authorized-moderators { moderator: moderator }))
)

(define-read-only (get-content-context (content-id uint))
  (ok (map-get? content-context-cache { content-id: content-id }))
)

(define-read-only (is-moderator-authorized (moderator principal))
  (match (map-get? authorized-moderators { moderator: moderator })
    moderator-info (ok (get authorized moderator-info))
    (ok false)
  )
)

(define-read-only (get-decision-counter)
  (ok (var-get decision-counter))
)

(define-read-only (get-appeal-counter)
  (ok (var-get appeal-counter))
)

(define-read-only (get-escalation-counter)
  (ok (var-get escalation-counter))
)

(define-read-only (get-learning-samples)
  (ok (var-get learning-samples))
)

(define-read-only (get-model-accuracy)
  (ok (var-get model-accuracy))
)


;; title: contextual-decision-engine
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

