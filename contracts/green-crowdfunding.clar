;; Green Project Crowdfunding DAO
;; A decentralized platform for funding sustainable and eco-friendly startups

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-member (err u101))
(define-constant err-already-member (err u102))
(define-constant err-insufficient-stake (err u103))
(define-constant err-proposal-not-found (err u104))
(define-constant err-voting-ended (err u105))
(define-constant err-voting-active (err u106))
(define-constant err-already-voted (err u107))
(define-constant err-quorum-not-met (err u108))
(define-constant err-proposal-not-approved (err u109))
(define-constant err-insufficient-funds (err u110))
(define-constant err-invalid-milestone (err u111))
(define-constant err-milestone-already-paid (err u112))
(define-constant err-invalid-amount (err u113))
(define-constant err-proposal-active (err u114))
(define-constant err-unauthorized (err u115))
(define-constant err-invalid-status (err u116))

;; Configuration constants
(define-constant minimum-stake u1000000) ;; 1 STX in microstacks
(define-constant proposal-fee u100000) ;; 0.1 STX
(define-constant voting-period u1440) ;; ~10 days in blocks
(define-constant quorum-percentage u30) ;; 30% of total stake
(define-constant milestone-count u5)

;; Data Variables
(define-data-var total-members uint u0)
(define-data-var total-stake uint u0)
(define-data-var proposal-counter uint u0)
(define-data-var treasury-balance uint u0)

;; Member structure
(define-map members
  principal
  {
    stake: uint,
    joined-at: uint,
    reputation: uint,
    proposals-created: uint,
    votes-cast: uint
  }
)

;; Proposal structure
(define-map proposals
  uint
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    funding-goal: uint,
    current-funding: uint,
    votes-for: uint,
    votes-against: uint,
    voting-ends: uint,
    created-at: uint,
    status: (string-ascii 20),
    milestones-completed: uint,
    total-milestones: uint
  }
)

;; Vote tracking
(define-map proposal-votes
  { proposal-id: uint, voter: principal }
  { vote: bool, weight: uint }
)

;; Contribution tracking
(define-map contributions
  { proposal-id: uint, contributor: principal }
  uint
)

;; Milestone tracking
(define-map milestone-payments
  { proposal-id: uint, milestone: uint }
  { paid: bool, amount: uint, paid-at: uint }
)

;; Read-only functions

(define-read-only (get-member (member principal))
  (map-get? members member)
)

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-contribution (proposal-id uint) (contributor principal))
  (default-to u0 (map-get? contributions { proposal-id: proposal-id, contributor: contributor }))
)

(define-read-only (get-milestone-payment (proposal-id uint) (milestone uint))
  (map-get? milestone-payments { proposal-id: proposal-id, milestone: milestone })
)

(define-read-only (get-total-members)
  (var-get total-members)
)

(define-read-only (get-total-stake)
  (var-get total-stake)
)

(define-read-only (get-proposal-count)
  (var-get proposal-counter)
)

(define-read-only (get-treasury-balance)
  (var-get treasury-balance)
)

(define-read-only (is-member (account principal))
  (is-some (map-get? members account))
)

(define-read-only (calculate-quorum)
  (/ (* (var-get total-stake) quorum-percentage) u100)
)

(define-read-only (is-voting-active (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal (< stacks-block-height (get voting-ends proposal))
    false
  )
)

;; Private functions

(define-private (calculate-member-voting-power (member principal))
  (match (map-get? members member)
    member-data (get stake member-data)
    u0
  )
)

(define-private (update-member-reputation (member principal) (change int))
  (match (map-get? members member)
    member-data
    (let
      (
        (current-rep (get reputation member-data))
        (new-rep (if (< change 0)
                    (if (>= current-rep (to-uint (* change -1)))
                      (- current-rep (to-uint (* change -1)))
                      u0)
                    (+ current-rep (to-uint change))))
      )
      (map-set members member (merge member-data { reputation: new-rep }))
      (ok true)
    )
    (err err-not-member)
  )
)

;; Public functions

;; Membership functions

(define-public (join-dao (stake-amount uint))
  (let
    (
      (sender tx-sender)
    )
    (asserts! (>= stake-amount minimum-stake) err-insufficient-stake)
    (asserts! (is-none (map-get? members sender)) err-already-member)
    
    (try! (stx-transfer? stake-amount sender (as-contract tx-sender)))
    
    (map-set members sender {
      stake: stake-amount,
      joined-at: stacks-block-height,
      reputation: u100,
      proposals-created: u0,
      votes-cast: u0
    })
    
    (var-set total-members (+ (var-get total-members) u1))
    (var-set total-stake (+ (var-get total-stake) stake-amount))
    
    (ok true)
  )
)

(define-public (increase-stake (additional-stake uint))
  (let
    (
      (sender tx-sender)
      (member-data (unwrap! (map-get? members sender) err-not-member))
    )
    (asserts! (> additional-stake u0) err-invalid-amount)
    
    (try! (stx-transfer? additional-stake sender (as-contract tx-sender)))
    
    (map-set members sender (merge member-data {
      stake: (+ (get stake member-data) additional-stake)
    }))
    
    (var-set total-stake (+ (var-get total-stake) additional-stake))
    
    (ok true)
  )
)

(define-public (withdraw-membership)
  (let
    (
      (sender tx-sender)
      (member-data (unwrap! (map-get? members sender) err-not-member))
      (stake-amount (get stake member-data))
    )
    (try! (as-contract (stx-transfer? stake-amount tx-sender sender)))
    
    (map-delete members sender)
    (var-set total-members (- (var-get total-members) u1))
    (var-set total-stake (- (var-get total-stake) stake-amount))
    
    (ok true)
  )
)

;; Proposal functions

(define-public (create-proposal 
  (title (string-ascii 100)) 
  (description (string-ascii 500)) 
  (funding-goal uint))
  (let
    (
      (sender tx-sender)
      (member-data (unwrap! (map-get? members sender) err-not-member))
      (proposal-id (+ (var-get proposal-counter) u1))
    )
    (asserts! (>= (get stake member-data) minimum-stake) err-insufficient-stake)
    (asserts! (> funding-goal u0) err-invalid-amount)
    
    (try! (stx-transfer? proposal-fee sender (as-contract tx-sender)))
    (var-set treasury-balance (+ (var-get treasury-balance) proposal-fee))
    
    (map-set proposals proposal-id {
      proposer: sender,
      title: title,
      description: description,
      funding-goal: funding-goal,
      current-funding: u0,
      votes-for: u0,
      votes-against: u0,
      voting-ends: (+ stacks-block-height voting-period),
      created-at: stacks-block-height,
      status: "pending",
      milestones-completed: u0,
      total-milestones: milestone-count
    })
    
    (map-set members sender (merge member-data {
      proposals-created: (+ (get proposals-created member-data) u1)
    }))
    
    (var-set proposal-counter proposal-id)
    (unwrap-panic (update-member-reputation sender 10))
    
    (ok proposal-id)
  )
)

(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
  (let
    (
      (sender tx-sender)
      (member-data (unwrap! (map-get? members sender) err-not-member))
      (proposal (unwrap! (map-get? proposals proposal-id) err-proposal-not-found))
      (voting-power (get stake member-data))
    )
    (asserts! (< stacks-block-height (get voting-ends proposal)) err-voting-ended)
    (asserts! (is-none (map-get? proposal-votes { proposal-id: proposal-id, voter: sender })) err-already-voted)
    
    (map-set proposal-votes { proposal-id: proposal-id, voter: sender } {
      vote: vote-for,
      weight: voting-power
    })
    
    (map-set proposals proposal-id (merge proposal {
      votes-for: (if vote-for (+ (get votes-for proposal) voting-power) (get votes-for proposal)),
      votes-against: (if vote-for (get votes-against proposal) (+ (get votes-against proposal) voting-power))
    }))
    
    (map-set members sender (merge member-data {
      votes-cast: (+ (get votes-cast member-data) u1)
    }))
    
    (unwrap-panic (update-member-reputation sender 5))
    
    (ok true)
  )
)

(define-public (finalize-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) err-proposal-not-found))
      (total-votes (+ (get votes-for proposal) (get votes-against proposal)))
      (quorum (calculate-quorum))
    )
    (asserts! (>= stacks-block-height (get voting-ends proposal)) err-voting-active)
    (asserts! (>= total-votes quorum) err-quorum-not-met)
    
    (let
      (
        (approved (> (get votes-for proposal) (get votes-against proposal)))
        (new-status (if approved "approved" "rejected"))
      )
      (map-set proposals proposal-id (merge proposal { status: new-status }))
      
      (if approved
        (unwrap-panic (update-member-reputation (get proposer proposal) 20))
        (unwrap-panic (update-member-reputation (get proposer proposal) -5))
      )
      
      (ok approved)
    )
  )
)

;; Funding functions

(define-public (contribute-to-proposal (proposal-id uint) (amount uint))
  (let
    (
      (sender tx-sender)
      (proposal (unwrap! (map-get? proposals proposal-id) err-proposal-not-found))
      (current-contribution (get-contribution proposal-id sender))
    )
    (asserts! (is-eq (get status proposal) "approved") err-proposal-not-approved)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (<= (+ (get current-funding proposal) amount) (get funding-goal proposal)) err-invalid-amount)
    
    (try! (stx-transfer? amount sender (as-contract tx-sender)))
    
    (map-set contributions { proposal-id: proposal-id, contributor: sender } 
      (+ current-contribution amount))
    
    (let
      (
        (new-funding (+ (get current-funding proposal) amount))
        (new-status (if (>= new-funding (get funding-goal proposal)) "funded" "approved"))
      )
      (map-set proposals proposal-id (merge proposal {
        current-funding: new-funding,
        status: new-status
      }))
      
      (if (is-eq new-status "funded")
        (unwrap-panic (update-member-reputation (get proposer proposal) 30))
        true
      )
    )
    
    (ok true)
  )
)

(define-public (release-milestone-funds (proposal-id uint) (milestone uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) err-proposal-not-found))
      (sender tx-sender)
    )
    (asserts! (is-eq sender (get proposer proposal)) err-unauthorized)
    (asserts! (is-eq (get status proposal) "funded") err-invalid-status)
    (asserts! (< milestone (get total-milestones proposal)) err-invalid-milestone)
    (asserts! (is-eq milestone (get milestones-completed proposal)) err-invalid-milestone)
    (asserts! (is-none (map-get? milestone-payments { proposal-id: proposal-id, milestone: milestone })) 
      err-milestone-already-paid)
    
    (let
      (
        (milestone-amount (/ (get funding-goal proposal) (get total-milestones proposal)))
      )
      (try! (as-contract (stx-transfer? milestone-amount tx-sender (get proposer proposal))))
      
      (map-set milestone-payments { proposal-id: proposal-id, milestone: milestone } {
        paid: true,
        amount: milestone-amount,
        paid-at: stacks-block-height
      })
      
      (let
        (
          (new-milestones-completed (+ (get milestones-completed proposal) u1))
          (new-status (if (is-eq new-milestones-completed (get total-milestones proposal)) 
                        "completed" 
                        "funded"))
        )
        (map-set proposals proposal-id (merge proposal {
          milestones-completed: new-milestones-completed,
          status: new-status
        }))
        
        (if (is-eq new-status "completed")
          (unwrap-panic (update-member-reputation (get proposer proposal) 50))
          true
        )
      )
      
      (ok milestone-amount)
    )
  )
)

;; Administrative functions

(define-public (emergency-withdraw (amount uint) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= amount (var-get treasury-balance)) err-insufficient-funds)
    
    (try! (as-contract (stx-transfer? amount tx-sender recipient)))
    (var-set treasury-balance (- (var-get treasury-balance) amount))
    
    (ok true)
  )
)

;; title: green-crowdfunding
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

