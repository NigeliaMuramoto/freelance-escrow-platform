;; Project Escrow Contract
;; Manages milestone-based escrow for freelance projects

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-insufficient-funds (err u105))
(define-constant err-already-completed (err u106))
(define-constant err-already-approved (err u107))
(define-constant err-dispute-active (err u108))
(define-constant err-deadline-passed (err u109))
(define-constant err-invalid-milestone (err u110))
(define-constant err-payment-failed (err u111))

;; Status constants
(define-constant status-created u1)
(define-constant status-funded u2)
(define-constant status-in-progress u3)
(define-constant status-submitted u4)
(define-constant status-approved u5)
(define-constant status-completed u6)
(define-constant status-disputed u7)
(define-constant status-cancelled u8)

;; Fee configuration (2% platform fee)
(define-constant platform-fee-percent u2)
(define-constant fee-denominator u100)

;; Data Variables
(define-data-var project-nonce uint u0)
(define-data-var milestone-nonce uint u0)
(define-data-var total-platform-fees uint u0)

;; Data Maps

;; Projects
(define-map projects
  uint
  {
    client: principal,
    freelancer: principal,
    total-amount: uint,
    paid-amount: uint,
    platform-fee: uint,
    status: uint,
    created-at: uint,
    title: (string-ascii 100),
    description: (string-utf8 500),
    milestone-count: uint
  }
)

;; Milestones
(define-map milestones
  { project-id: uint, milestone-id: uint }
  {
    amount: uint,
    description: (string-utf8 256),
    deadline: uint,
    status: uint,
    submitted-at: (optional uint),
    approved-at: (optional uint),
    submission-url: (optional (string-ascii 256))
  }
)

;; Escrow balances
(define-map escrow-balances
  uint
  { balance: uint }
)

;; Disputes
(define-map disputes
  uint
  {
    raised-by: principal,
    reason: (string-utf8 500),
    raised-at: uint,
    resolved: bool,
    resolution: (optional (string-utf8 256))
  }
)

;; User project participation
(define-map user-projects
  { user: principal, index: uint }
  { project-id: uint }
)

;; User project counts
(define-map user-project-count
  principal
  { count: uint }
)

;; Read-only functions

;; Get project details
(define-read-only (get-project (project-id uint))
  (ok (map-get? projects project-id))
)

;; Get milestone details
(define-read-only (get-milestone (project-id uint) (milestone-id uint))
  (ok (map-get? milestones { project-id: project-id, milestone-id: milestone-id }))
)

;; Get escrow balance for project
(define-read-only (get-escrow-balance (project-id uint))
  (match (map-get? escrow-balances project-id)
    balance (ok (get balance balance))
    (ok u0)
  )
)

;; Get dispute information
(define-read-only (get-dispute (project-id uint))
  (ok (map-get? disputes project-id))
)

;; Get user project count
(define-read-only (get-user-project-count (user principal))
  (match (map-get? user-project-count user)
    record (ok (get count record))
    (ok u0)
  )
)

;; Get total platform fees collected
(define-read-only (get-total-platform-fees)
  (ok (var-get total-platform-fees))
)

;; Calculate platform fee
(define-read-only (calculate-platform-fee (amount uint))
  (ok (/ (* amount platform-fee-percent) fee-denominator))
)

;; Check if user is project participant
(define-read-only (is-project-participant (project-id uint) (user principal))
  (match (map-get? projects project-id)
    project
      (ok (or (is-eq (get client project) user)
              (is-eq (get freelancer project) user)))
    (ok false)
  )
)

;; Public functions

;; Create a new project
(define-public (create-project 
    (freelancer principal)
    (title (string-ascii 100))
    (description (string-utf8 500))
    (milestone-count-input uint))
  (let
    (
      (project-id (var-get project-nonce))
      (client tx-sender)
    )
    (asserts! (> milestone-count-input u0) (err err-invalid-milestone))
    (asserts! (not (is-eq client freelancer)) (err err-unauthorized))
    
    ;; Create project
    (map-set projects project-id {
      client: client,
      freelancer: freelancer,
      total-amount: u0,
      paid-amount: u0,
      platform-fee: u0,
      status: status-created,
      created-at: stacks-block-height,
      title: title,
      description: description,
      milestone-count: milestone-count-input
    })
    
    ;; Initialize escrow balance
    (map-set escrow-balances project-id { balance: u0 })
    
    ;; Track user projects
    (let ((client-count (default-to { count: u0 } (map-get? user-project-count client))))
      (map-set user-projects { user: client, index: (get count client-count) } { project-id: project-id })
      (map-set user-project-count client { count: (+ (get count client-count) u1) })
    )
    
    (let ((freelancer-count (default-to { count: u0 } (map-get? user-project-count freelancer))))
      (map-set user-projects { user: freelancer, index: (get count freelancer-count) } { project-id: project-id })
      (map-set user-project-count freelancer { count: (+ (get count freelancer-count) u1) })
    )
    
    (var-set project-nonce (+ project-id u1))
    (ok project-id)
  )
)

;; Add milestone to project
(define-public (add-milestone
    (project-id uint)
    (amount uint)
    (description (string-utf8 256))
    (deadline uint))
  (let
    (
      (project (unwrap! (map-get? projects project-id) (err err-not-found)))
      (milestone-id (get milestone-count project))
    )
    (asserts! (is-eq tx-sender (get client project)) (err err-unauthorized))
    (asserts! (> amount u0) (err err-invalid-amount))
    (asserts! (is-eq (get status project) status-created) (err err-invalid-status))
    
    ;; Create milestone
    (map-set milestones { project-id: project-id, milestone-id: milestone-id } {
      amount: amount,
      description: description,
      deadline: deadline,
      status: status-created,
      submitted-at: none,
      approved-at: none,
      submission-url: none
    })
    
    ;; Update project total amount
    (map-set projects project-id (merge project {
      total-amount: (+ (get total-amount project) amount)
    }))
    
    (ok milestone-id)
  )
)

;; Fund project (deposit into escrow)
(define-public (fund-project (project-id uint))
  (let
    (
      (project (unwrap! (map-get? projects project-id) (err err-not-found)))
      (escrow (unwrap! (map-get? escrow-balances project-id) (err err-not-found)))
      (amount (get total-amount project))
      (fee (unwrap! (calculate-platform-fee amount) (err err-invalid-amount)))
      (total-required (+ amount fee))
    )
    (asserts! (is-eq tx-sender (get client project)) (err err-unauthorized))
    (asserts! (is-eq (get status project) status-created) (err err-invalid-status))
    (asserts! (> amount u0) (err err-invalid-amount))
    
    ;; Transfer funds to contract
    (unwrap! (stx-transfer? total-required tx-sender (as-contract tx-sender)) (err err-payment-failed))
    
    ;; Update escrow balance
    (map-set escrow-balances project-id { balance: amount })
    
    ;; Update project status and fee
    (map-set projects project-id (merge project {
      status: status-funded,
      platform-fee: fee
    }))
    
    (ok true)
  )
)

;; Start project
(define-public (start-project (project-id uint))
  (let
    (
      (project (unwrap! (map-get? projects project-id) (err err-not-found)))
    )
    (asserts! (is-eq tx-sender (get freelancer project)) (err err-unauthorized))
    (asserts! (is-eq (get status project) status-funded) (err err-invalid-status))
    
    (map-set projects project-id (merge project {
      status: status-in-progress
    }))
    (ok true)
  )
)

;; Submit milestone
(define-public (submit-milestone
    (project-id uint)
    (milestone-id uint)
    (submission-url (string-ascii 256)))
  (let
    (
      (project (unwrap! (map-get? projects project-id) (err err-not-found)))
      (milestone (unwrap! (map-get? milestones { project-id: project-id, milestone-id: milestone-id }) (err err-not-found)))
    )
    (asserts! (is-eq tx-sender (get freelancer project)) (err err-unauthorized))
    (asserts! (is-eq (get status milestone) status-created) (err err-invalid-status))
    
    (map-set milestones { project-id: project-id, milestone-id: milestone-id } (merge milestone {
      status: status-submitted,
      submitted-at: (some stacks-block-height),
      submission-url: (some submission-url)
    }))
    (ok true)
  )
)

;; Approve milestone and release payment
(define-public (approve-milestone (project-id uint) (milestone-id uint))
  (let
    (
      (project (unwrap! (map-get? projects project-id) (err err-not-found)))
      (milestone (unwrap! (map-get? milestones { project-id: project-id, milestone-id: milestone-id }) (err err-not-found)))
      (escrow (unwrap! (map-get? escrow-balances project-id) (err err-not-found)))
      (payment-amount (get amount milestone))
    )
    (asserts! (is-eq tx-sender (get client project)) (err err-unauthorized))
    (asserts! (is-eq (get status milestone) status-submitted) (err err-invalid-status))
    (asserts! (>= (get balance escrow) payment-amount) (err err-insufficient-funds))
    
    ;; Transfer payment to freelancer
    (unwrap! (as-contract (stx-transfer? payment-amount tx-sender (get freelancer project))) (err err-payment-failed))
    
    ;; Update escrow balance
    (map-set escrow-balances project-id { balance: (- (get balance escrow) payment-amount) })
    
    ;; Update milestone status
    (map-set milestones { project-id: project-id, milestone-id: milestone-id } (merge milestone {
      status: status-approved,
      approved-at: (some stacks-block-height)
    }))
    
    ;; Update project paid amount
    (map-set projects project-id (merge project {
      paid-amount: (+ (get paid-amount project) payment-amount)
    }))
    
    ;; Check if all milestones completed
    (if (is-eq (+ (get paid-amount project) payment-amount) (get total-amount project))
      (begin
        (map-set projects project-id (merge project {
          status: status-completed,
          paid-amount: (+ (get paid-amount project) payment-amount)
        }))
        ;; Transfer platform fee
        (unwrap! (as-contract (stx-transfer? (get platform-fee project) tx-sender contract-owner)) (err err-payment-failed))
        (var-set total-platform-fees (+ (var-get total-platform-fees) (get platform-fee project)))
      )
      true
    )
    
    (ok true)
  )
)

;; Raise dispute
(define-public (raise-dispute (project-id uint) (reason (string-utf8 500)))
  (let
    (
      (project (unwrap! (map-get? projects project-id) (err err-not-found)))
      (caller tx-sender)
    )
    (asserts! (or (is-eq caller (get client project))
                  (is-eq caller (get freelancer project)))
              (err err-unauthorized))
    (asserts! (is-none (map-get? disputes project-id)) (err err-dispute-active))
    
    (map-set disputes project-id {
      raised-by: caller,
      reason: reason,
      raised-at: stacks-block-height,
      resolved: false,
      resolution: none
    })
    
    (map-set projects project-id (merge project {
      status: status-disputed
    }))
    
    (ok true)
  )
)

;; Resolve dispute (admin only)
(define-public (resolve-dispute
    (project-id uint)
    (refund-to-client uint)
    (pay-to-freelancer uint)
    (resolution-text (string-utf8 256)))
  (let
    (
      (project (unwrap! (map-get? projects project-id) (err err-not-found)))
      (dispute (unwrap! (map-get? disputes project-id) (err err-not-found)))
      (escrow (unwrap! (map-get? escrow-balances project-id) (err err-not-found)))
    )
    (asserts! (is-eq tx-sender contract-owner) (err err-owner-only))
    (asserts! (not (get resolved dispute)) (err err-already-completed))
    (asserts! (is-eq (+ refund-to-client pay-to-freelancer) (get balance escrow)) (err err-invalid-amount))
    
    ;; Process refund if any
    (if (> refund-to-client u0)
      (unwrap! (as-contract (stx-transfer? refund-to-client tx-sender (get client project))) (err err-payment-failed))
      true
    )
    
    ;; Process payment if any
    (if (> pay-to-freelancer u0)
      (unwrap! (as-contract (stx-transfer? pay-to-freelancer tx-sender (get freelancer project))) (err err-payment-failed))
      true
    )
    
    ;; Update escrow
    (map-set escrow-balances project-id { balance: u0 })
    
    ;; Update dispute
    (map-set disputes project-id (merge dispute {
      resolved: true,
      resolution: (some resolution-text)
    }))
    
    ;; Update project
    (map-set projects project-id (merge project {
      status: status-completed
    }))
    
    (ok true)
  )
)

;; Cancel project (only if not funded)
(define-public (cancel-project (project-id uint))
  (let
    (
      (project (unwrap! (map-get? projects project-id) (err err-not-found)))
    )
    (asserts! (is-eq tx-sender (get client project)) (err err-unauthorized))
    (asserts! (is-eq (get status project) status-created) (err err-invalid-status))
    
    (map-set projects project-id (merge project {
      status: status-cancelled
    }))
    (ok true)
  )
)

;; title: project-escrow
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

