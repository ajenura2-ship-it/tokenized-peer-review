;; Tokenized Academic Peer Review Rewards System
;; A decentralized platform rewarding researchers for scholarly manuscript evaluation

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-insufficient-stake (err u105))
(define-constant err-invalid-amount (err u106))
(define-constant err-already-reviewed (err u107))
(define-constant err-not-validated (err u108))
(define-constant err-invalid-reputation (err u109))
(define-constant err-paper-completed (err u110))
(define-constant err-inactive-reviewer (err u111))

;; Minimum stake required for paper submission (1000 tokens)
(define-constant min-stake-amount u1000)

;; Base reward amount per review (500 tokens)
(define-constant base-reward-rate u500)

;; Data Variables
(define-data-var total-papers-submitted uint u0)
(define-data-var total-reviews-completed uint u0)
(define-data-var total-rewards-distributed uint u0)
(define-data-var current-base-reward uint base-reward-rate)
(define-data-var next-paper-id uint u1)
(define-data-var next-review-id uint u1)

;; Paper status types
(define-constant status-pending u1)
(define-constant status-in-review u2)
(define-constant status-completed u3)
(define-constant status-disputed u4)

;; Review validation states
(define-constant validation-pending u1)
(define-constant validation-approved u2)
(define-constant validation-rejected u3)
(define-constant validation-disputed u4)

;; Data Maps

;; Papers submitted for review
(define-map papers
  { paper-id: uint }
  {
    author: principal,
    title: (string-ascii 256),
    subject-area: (string-ascii 128),
    submission-time: uint,
    required-reviews: uint,
    completed-reviews: uint,
    status: uint,
    staked-amount: uint,
    is-active: bool
  }
)

;; Reviews submitted by reviewers
(define-map reviews
  { review-id: uint }
  {
    reviewer: principal,
    paper-id: uint,
    submission-time: uint,
    validation-status: uint,
    reward-amount: uint,
    quality-score: uint,
    feedback-hash: (buff 32)
  }
)

;; Reviewer profiles and statistics
(define-map reviewers
  { reviewer: principal }
  {
    registration-time: uint,
    total-reviews: uint,
    total-rewards-earned: uint,
    reputation-score: uint,
    specialization: (string-ascii 128),
    is-active: bool,
    pending-withdrawals: uint
  }
)

;; Track which reviewers have reviewed which papers
(define-map paper-reviewers
  { paper-id: uint, reviewer: principal }
  { review-id: uint, completed: bool }
)

;; Dispute records
(define-map disputes
  { review-id: uint }
  {
    initiator: principal,
    reason: (string-ascii 256),
    dispute-time: uint,
    resolved: bool,
    resolution: (optional (string-ascii 256))
  }
)

;; Public Functions

;; Submit a paper for peer review
(define-public (submit-paper (title (string-ascii 256)) (subject-area (string-ascii 128)) (required-reviews uint) (stake-amount uint))
  (let
    (
      (paper-id (var-get next-paper-id))
      (current-time stacks-block-height)
    )
    (asserts! (>= stake-amount min-stake-amount) err-insufficient-stake)
    (asserts! (> required-reviews u0) err-invalid-amount)
    (asserts! (and (> (len title) u0) (<= (len title) u256)) err-invalid-amount)
    
    (map-set papers
      { paper-id: paper-id }
      {
        author: tx-sender,
        title: title,
        subject-area: subject-area,
        submission-time: current-time,
        required-reviews: required-reviews,
        completed-reviews: u0,
        status: status-pending,
        staked-amount: stake-amount,
        is-active: true
      }
    )
    
    (var-set next-paper-id (+ paper-id u1))
    (var-set total-papers-submitted (+ (var-get total-papers-submitted) u1))
    (ok paper-id)
  )
)

;; Register as a reviewer
(define-public (register-reviewer (specialization (string-ascii 128)))
  (let
    (
      (existing-reviewer (map-get? reviewers { reviewer: tx-sender }))
    )
    (asserts! (is-none existing-reviewer) err-already-exists)
    (asserts! (> (len specialization) u0) err-invalid-amount)
    
    (map-set reviewers
      { reviewer: tx-sender }
      {
        registration-time: stacks-block-height,
        total-reviews: u0,
        total-rewards-earned: u0,
        reputation-score: u50,
        specialization: specialization,
        is-active: true,
        pending-withdrawals: u0
      }
    )
    (ok true)
  )
)

;; Assign a review to yourself
(define-public (assign-review (paper-id uint))
  (let
    (
      (paper (unwrap! (map-get? papers { paper-id: paper-id }) err-not-found))
      (reviewer-profile (unwrap! (map-get? reviewers { reviewer: tx-sender }) err-not-found))
      (already-assigned (map-get? paper-reviewers { paper-id: paper-id, reviewer: tx-sender }))
    )
    (asserts! (get is-active reviewer-profile) err-inactive-reviewer)
    (asserts! (get is-active paper) err-invalid-status)
    (asserts! (is-none already-assigned) err-already-reviewed)
    (asserts! (< (get completed-reviews paper) (get required-reviews paper)) err-paper-completed)
    (asserts! (not (is-eq (get author paper) tx-sender)) err-unauthorized)
    
    (map-set paper-reviewers
      { paper-id: paper-id, reviewer: tx-sender }
      { review-id: u0, completed: false }
    )
    
    (map-set papers
      { paper-id: paper-id }
      (merge paper { status: status-in-review })
    )
    (ok true)
  )
)

;; Submit a review for a paper
(define-public (submit-review (paper-id uint) (quality-score uint) (feedback-hash (buff 32)))
  (let
    (
      (paper (unwrap! (map-get? papers { paper-id: paper-id }) err-not-found))
      (reviewer-profile (unwrap! (map-get? reviewers { reviewer: tx-sender }) err-not-found))
      (assignment (unwrap! (map-get? paper-reviewers { paper-id: paper-id, reviewer: tx-sender }) err-unauthorized))
      (review-id (var-get next-review-id))
      (reward (calculate-review-reward (get reputation-score reviewer-profile)))
    )
    (asserts! (get is-active paper) err-invalid-status)
    (asserts! (not (get completed assignment)) err-already-reviewed)
    (asserts! (and (>= quality-score u1) (<= quality-score u100)) err-invalid-amount)
    
    (map-set reviews
      { review-id: review-id }
      {
        reviewer: tx-sender,
        paper-id: paper-id,
        submission-time: stacks-block-height,
        validation-status: validation-pending,
        reward-amount: reward,
        quality-score: quality-score,
        feedback-hash: feedback-hash
      }
    )
    
    (map-set paper-reviewers
      { paper-id: paper-id, reviewer: tx-sender }
      { review-id: review-id, completed: true }
    )
    
    (var-set next-review-id (+ review-id u1))
    (ok review-id)
  )
)

;; Validate a submitted review (admin function)
(define-public (validate-review (review-id uint) (approved bool))
  (let
    (
      (review (unwrap! (map-get? reviews { review-id: review-id }) err-not-found))
      (paper-id (get paper-id review))
      (paper (unwrap! (map-get? papers { paper-id: paper-id }) err-not-found))
      (reviewer-profile (unwrap! (map-get? reviewers { reviewer: (get reviewer review) }) err-not-found))
      (new-validation-status (if approved validation-approved validation-rejected))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get validation-status review) validation-pending) err-invalid-status)
    
    (map-set reviews
      { review-id: review-id }
      (merge review { validation-status: new-validation-status })
    )
    
    (if approved
      (begin
        (map-set reviewers
          { reviewer: (get reviewer review) }
          (merge reviewer-profile 
            {
              total-reviews: (+ (get total-reviews reviewer-profile) u1),
              pending-withdrawals: (+ (get pending-withdrawals reviewer-profile) (get reward-amount review))
            }
          )
        )
        
        (let
          (
            (new-completed (+ (get completed-reviews paper) u1))
            (new-status (if (>= new-completed (get required-reviews paper)) status-completed (get status paper)))
          )
          (map-set papers
            { paper-id: paper-id }
            (merge paper 
              {
                completed-reviews: new-completed,
                status: new-status
              }
            )
          )
        )
        
        (var-set total-reviews-completed (+ (var-get total-reviews-completed) u1))
        (ok true)
      )
      (ok false)
    )
  )
)

;; Withdraw accumulated rewards
(define-public (withdraw-rewards)
  (let
    (
      (reviewer-profile (unwrap! (map-get? reviewers { reviewer: tx-sender }) err-not-found))
      (pending-amount (get pending-withdrawals reviewer-profile))
    )
    (asserts! (> pending-amount u0) err-invalid-amount)
    
    (map-set reviewers
      { reviewer: tx-sender }
      (merge reviewer-profile 
        {
          total-rewards-earned: (+ (get total-rewards-earned reviewer-profile) pending-amount),
          pending-withdrawals: u0
        }
      )
    )
    
    (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) pending-amount))
    (ok pending-amount)
  )
)

;; Dispute a review
(define-public (dispute-review (review-id uint) (reason (string-ascii 256)))
  (let
    (
      (review (unwrap! (map-get? reviews { review-id: review-id }) err-not-found))
      (paper (unwrap! (map-get? papers { paper-id: (get paper-id review) }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get author paper)) err-unauthorized)
    (asserts! (is-eq (get validation-status review) validation-approved) err-invalid-status)
    
    (map-set disputes
      { review-id: review-id }
      {
        initiator: tx-sender,
        reason: reason,
        dispute-time: stacks-block-height,
        resolved: false,
        resolution: none
      }
    )
    
    (map-set reviews
      { review-id: review-id }
      (merge review { validation-status: validation-disputed })
    )
    (ok true)
  )
)

;; Resolve a dispute (admin function)
(define-public (resolve-dispute (review-id uint) (resolution (string-ascii 256)) (uphold-review bool))
  (let
    (
      (dispute (unwrap! (map-get? disputes { review-id: review-id }) err-not-found))
      (review (unwrap! (map-get? reviews { review-id: review-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (get resolved dispute)) err-invalid-status)
    
    (map-set disputes
      { review-id: review-id }
      (merge dispute 
        {
          resolved: true,
          resolution: (some resolution)
        }
      )
    )
    
    (if uphold-review
      (map-set reviews
        { review-id: review-id }
        (merge review { validation-status: validation-approved })
      )
      (map-set reviews
        { review-id: review-id }
        (merge review { validation-status: validation-rejected })
      )
    )
    (ok true)
  )
)

;; Update reviewer reputation (admin function)
(define-public (update-reputation (reviewer principal) (new-reputation uint))
  (let
    (
      (reviewer-profile (unwrap! (map-get? reviewers { reviewer: reviewer }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-reputation u100) err-invalid-reputation)
    
    (map-set reviewers
      { reviewer: reviewer }
      (merge reviewer-profile { reputation-score: new-reputation })
    )
    (ok true)
  )
)

;; Update base reward rate (admin function)
(define-public (update-base-reward (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-rate u0) err-invalid-amount)
    (var-set current-base-reward new-rate)
    (ok true)
  )
)

;; Deactivate a reviewer (admin function)
(define-public (deactivate-reviewer (reviewer principal))
  (let
    (
      (reviewer-profile (unwrap! (map-get? reviewers { reviewer: reviewer }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set reviewers
      { reviewer: reviewer }
      (merge reviewer-profile { is-active: false })
    )
    (ok true)
  )
)

;; Read-Only Functions

;; Get paper details
(define-read-only (get-paper-details (paper-id uint))
  (map-get? papers { paper-id: paper-id })
)

;; Get review details
(define-read-only (get-review-details (review-id uint))
  (map-get? reviews { review-id: review-id })
)

;; Get reviewer profile
(define-read-only (get-reviewer-profile (reviewer principal))
  (map-get? reviewers { reviewer: reviewer })
)

;; Get reviewer reputation score
(define-read-only (get-reviewer-reputation (reviewer principal))
  (match (map-get? reviewers { reviewer: reviewer })
    reviewer-data (ok (get reputation-score reviewer-data))
    err-not-found
  )
)

;; Get total papers submitted
(define-read-only (get-total-papers)
  (ok (var-get total-papers-submitted))
)

;; Get total reviews completed
(define-read-only (get-total-reviews)
  (ok (var-get total-reviews-completed))
)

;; Get total rewards distributed
(define-read-only (get-total-rewards)
  (ok (var-get total-rewards-distributed))
)

;; Get current base reward rate
(define-read-only (get-base-reward-rate)
  (ok (var-get current-base-reward))
)

;; Check if reviewer has reviewed a paper
(define-read-only (has-reviewed-paper (paper-id uint) (reviewer principal))
  (match (map-get? paper-reviewers { paper-id: paper-id, reviewer: reviewer })
    assignment (ok (get completed assignment))
    (ok false)
  )
)

;; Get dispute details
(define-read-only (get-dispute-details (review-id uint))
  (map-get? disputes { review-id: review-id })
)

;; Calculate reward based on reputation
(define-read-only (calculate-reward (reputation uint))
  (ok (calculate-review-reward reputation))
)

;; Private Functions

;; Calculate review reward based on reputation score
(define-private (calculate-review-reward (reputation uint))
  (let
    (
      (base (var-get current-base-reward))
      (multiplier (/ reputation u50))
    )
    (if (> multiplier u0)
      (* base multiplier)
      base
    )
  )
)

;; title: peer-review-rewards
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

