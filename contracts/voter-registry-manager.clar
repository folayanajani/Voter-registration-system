;; Voter Registry Manager Smart Contract
;; Register voters, verify eligibility, prevent duplicate registration, maintain privacy, and ensure electoral integrity

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-registered (err u103))
(define-constant err-not-eligible (err u104))
(define-constant err-invalid-district (err u105))
(define-constant err-duplicate-identity (err u106))
(define-constant err-registration-closed (err u107))

;; Data Variables
(define-data-var voter-counter uint u0)
(define-data-var registration-open bool true)
(define-data-var minimum-age uint u18)

;; Registration status constants
(define-constant status-active "active")
(define-constant status-suspended "suspended")
(define-constant status-revoked "revoked")
(define-constant status-pending "pending")

;; Data Maps

;; Voter registrations
(define-map voters
  { voter-id: uint }
  {
    principal-id: principal,
    identity-hash: (buff 32),
    district-id: uint,
    registration-date: uint,
    status: (string-ascii 20),
    eligibility-verified: bool,
    last-updated: uint
  }
)

;; Principal to voter ID mapping
(define-map principal-voters
  { principal-id: principal }
  { voter-id: uint }
)

;; Identity hash to voter ID (prevent duplicates)
(define-map identity-voter-map
  { identity-hash: (buff 32) }
  { voter-id: uint }
)

;; District voter counts
(define-map district-counts
  { district-id: uint }
  { 
    total-voters: uint,
    active-voters: uint
  }
)

;; Eligibility records
(define-map eligibility-proofs
  { voter-id: uint }
  {
    proof-hash: (buff 64),
    verified-by: principal,
    verification-date: uint,
    expiration-date: uint
  }
)

;; Election officials authorization
(define-map election-officials
  { official: principal }
  { 
    authorized: bool,
    name: (string-utf8 128),
    jurisdiction: uint
  }
)

;; Registration history tracking
(define-map registration-history
  { voter-id: uint, event-number: uint }
  {
    event-type: (string-ascii 20),
    timestamp: uint,
    performed-by: principal,
    notes: (string-utf8 256)
  }
)

;; History event counter per voter
(define-map voter-event-counts
  { voter-id: uint }
  { count: uint }
)

;; Initialize contract owner as election official
(map-set election-officials 
  { official: contract-owner } 
  { authorized: true, name: u"Contract Owner", jurisdiction: u0 }
)

;; Private Functions

(define-private (is-official (user principal))
  (default-to false (get authorized (map-get? election-officials { official: user })))
)

(define-private (is-identity-registered (identity-hash (buff 32)))
  (is-some (map-get? identity-voter-map { identity-hash: identity-hash }))
)

(define-private (is-principal-registered (principal-id principal))
  (is-some (map-get? principal-voters { principal-id: principal-id }))
)

(define-private (record-event (voter-id uint) (event-type (string-ascii 20)) (notes (string-utf8 256)))
  (let
    (
      (event-count (default-to { count: u0 } (map-get? voter-event-counts { voter-id: voter-id })))
      (next-event (+ (get count event-count) u1))
    )
    (map-set registration-history
      { voter-id: voter-id, event-number: next-event }
      {
        event-type: event-type,
        timestamp: block-height,
        performed-by: tx-sender,
        notes: notes
      }
    )
    (map-set voter-event-counts
      { voter-id: voter-id }
      { count: next-event }
    )
    true
  )
)

(define-private (update-district-count (district-id uint) (increment bool) (active bool))
  (let
    (
      (current (default-to { total-voters: u0, active-voters: u0 } 
                           (map-get? district-counts { district-id: district-id })))
    )
    (map-set district-counts
      { district-id: district-id }
      {
        total-voters: (if increment 
                        (+ (get total-voters current) u1)
                        (- (get total-voters current) u1)),
        active-voters: (if (and increment active)
                         (+ (get active-voters current) u1)
                         (if (and (not increment) active)
                           (- (get active-voters current) u1)
                           (get active-voters current)))
      }
    )
    true
  )
)

;; Public Functions

;; Manage election officials
(define-public (add-election-official (official principal) (name (string-utf8 128)) (jurisdiction uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set election-officials 
      { official: official } 
      { authorized: true, name: name, jurisdiction: jurisdiction }
    ))
  )
)

(define-public (remove-election-official (official principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? election-officials { official: official })
      existing (ok (map-set election-officials 
        { official: official } 
        (merge existing { authorized: false })
      ))
      err-not-found
    )
  )
)

;; Control registration period
(define-public (toggle-registration (open bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set registration-open open)
    (ok true)
  )
)

;; Register a new voter
(define-public (register-voter
    (identity-hash (buff 32))
    (district-id uint)
    (eligibility-proof (buff 64))
  )
  (let
    (
      (voter-id (+ (var-get voter-counter) u1))
    )
    (asserts! (var-get registration-open) err-registration-closed)
    (asserts! (is-official tx-sender) err-unauthorized)
    (asserts! (not (is-identity-registered identity-hash)) err-duplicate-identity)
    (asserts! (not (is-principal-registered tx-sender)) err-already-registered)
    (asserts! (> district-id u0) err-invalid-district)
    
    ;; Create voter record
    (map-set voters
      { voter-id: voter-id }
      {
        principal-id: tx-sender,
        identity-hash: identity-hash,
        district-id: district-id,
        registration-date: block-height,
        status: status-pending,
        eligibility-verified: false,
        last-updated: block-height
      }
    )
    
    ;; Create mappings
    (map-set principal-voters
      { principal-id: tx-sender }
      { voter-id: voter-id }
    )
    (map-set identity-voter-map
      { identity-hash: identity-hash }
      { voter-id: voter-id }
    )
    
    ;; Store eligibility proof
    (map-set eligibility-proofs
      { voter-id: voter-id }
      {
        proof-hash: eligibility-proof,
        verified-by: tx-sender,
        verification-date: block-height,
        expiration-date: (+ block-height u52560) ;; ~1 year
      }
    )
    
    ;; Update district count
    (update-district-count district-id true false)
    
    ;; Record event
    (record-event voter-id "registration" u"Voter registered")
    
    (var-set voter-counter voter-id)
    (ok voter-id)
  )
)

;; Verify voter eligibility
(define-public (verify-voter-eligibility (voter-id uint))
  (let
    (
      (voter (unwrap! (map-get? voters { voter-id: voter-id }) err-not-found))
    )
    (asserts! (is-official tx-sender) err-unauthorized)
    (asserts! (is-eq (get status voter) status-pending) err-not-eligible)
    
    ;; Update voter status
    (map-set voters
      { voter-id: voter-id }
      (merge voter {
        status: status-active,
        eligibility-verified: true,
        last-updated: block-height
      })
    )
    
    ;; Update district active count
    (update-district-count (get district-id voter) false true)
    
    ;; Record event
    (record-event voter-id "verification" u"Eligibility verified")
    
    (ok true)
  )
)

;; Update voter district
(define-public (update-voter-district (voter-id uint) (new-district uint))
  (let
    (
      (voter (unwrap! (map-get? voters { voter-id: voter-id }) err-not-found))
      (old-district (get district-id voter))
      (is-active (is-eq (get status voter) status-active))
    )
    (asserts! (is-official tx-sender) err-unauthorized)
    (asserts! (> new-district u0) err-invalid-district)
    (asserts! (not (is-eq old-district new-district)) err-invalid-district)
    
    ;; Update voter record
    (map-set voters
      { voter-id: voter-id }
      (merge voter {
        district-id: new-district,
        last-updated: block-height
      })
    )
    
    ;; Update district counts
    (update-district-count old-district false is-active)
    (update-district-count new-district true is-active)
    
    ;; Record event
    (record-event voter-id "district-change" u"District updated")
    
    (ok true)
  )
)

;; Suspend voter registration
(define-public (suspend-voter (voter-id uint) (reason (string-utf8 256)))
  (let
    (
      (voter (unwrap! (map-get? voters { voter-id: voter-id }) err-not-found))
    )
    (asserts! (is-official tx-sender) err-unauthorized)
    (asserts! (is-eq (get status voter) status-active) err-not-eligible)
    
    ;; Update status
    (map-set voters
      { voter-id: voter-id }
      (merge voter {
        status: status-suspended,
        last-updated: block-height
      })
    )
    
    ;; Update active count
    (update-district-count (get district-id voter) false true)
    
    ;; Record event
    (record-event voter-id "suspension" reason)
    
    (ok true)
  )
)

;; Revoke voter registration
(define-public (revoke-voter (voter-id uint) (reason (string-utf8 256)))
  (let
    (
      (voter (unwrap! (map-get? voters { voter-id: voter-id }) err-not-found))
      (was-active (is-eq (get status voter) status-active))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    ;; Update status
    (map-set voters
      { voter-id: voter-id }
      (merge voter {
        status: status-revoked,
        last-updated: block-height
      })
    )
    
    ;; Update counts if was active
    (if was-active
      (update-district-count (get district-id voter) false true)
      true
    )
    
    ;; Record event
    (record-event voter-id "revocation" reason)
    
    (ok true)
  )
)

;; Restore suspended voter
(define-public (restore-voter (voter-id uint))
  (let
    (
      (voter (unwrap! (map-get? voters { voter-id: voter-id }) err-not-found))
    )
    (asserts! (is-official tx-sender) err-unauthorized)
    (asserts! (is-eq (get status voter) status-suspended) err-not-eligible)
    
    ;; Restore to active
    (map-set voters
      { voter-id: voter-id }
      (merge voter {
        status: status-active,
        last-updated: block-height
      })
    )
    
    ;; Update active count
    (update-district-count (get district-id voter) false true)
    
    ;; Record event
    (record-event voter-id "restoration" u"Registration restored")
    
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-voter (voter-id uint))
  (map-get? voters { voter-id: voter-id })
)

(define-read-only (get-voter-by-principal (principal-id principal))
  (match (map-get? principal-voters { principal-id: principal-id })
    mapping (get-voter (get voter-id mapping))
    none
  )
)

(define-read-only (check-registration (identity-hash (buff 32)))
  (map-get? identity-voter-map { identity-hash: identity-hash })
)

(define-read-only (is-voter-registered (principal-id principal))
  (is-principal-registered principal-id)
)

(define-read-only (get-eligibility-proof (voter-id uint))
  (map-get? eligibility-proofs { voter-id: voter-id })
)

(define-read-only (get-district-stats (district-id uint))
  (map-get? district-counts { district-id: district-id })
)

(define-read-only (get-registration-history (voter-id uint) (event-number uint))
  (map-get? registration-history { voter-id: voter-id, event-number: event-number })
)

(define-read-only (get-voter-event-count (voter-id uint))
  (map-get? voter-event-counts { voter-id: voter-id })
)

(define-read-only (is-election-official (official principal))
  (is-official official)
)

(define-read-only (is-registration-open)
  (var-get registration-open)
)

(define-read-only (get-total-voters)
  (var-get voter-counter)
)

(define-read-only (get-minimum-age)
  (var-get minimum-age)
)


;; title: voter-registry-manager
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

