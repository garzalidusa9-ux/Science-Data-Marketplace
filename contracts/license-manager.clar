;; License Manager Contract
;; Issue usage licenses, enforce restrictions, track citations

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-insufficient-payment (err u203))
(define-constant err-license-expired (err u204))
(define-constant err-invalid-duration (err u205))
(define-constant err-dataset-inactive (err u206))
(define-constant err-license-inactive (err u207))

;; License duration limits (in blocks)
(define-constant min-duration-blocks u4320) ;; ~30 days
(define-constant max-duration-blocks u52560) ;; ~365 days
(define-constant perpetual-duration u0) ;; 0 = perpetual

;; Data Variables
(define-data-var license-counter uint u0)
(define-data-var citation-counter uint u0)
(define-data-var total-licenses-issued uint u0)
(define-data-var total-revenue uint u0)

;; Data Maps

;; License records
(define-map licenses
  uint ;; license-id
  {
    dataset-id: uint,
    licensee: principal,
    provider: principal,
    license-fee: uint,
    issue-block: uint,
    expiration-block: uint,
    restrictions: (string-ascii 200),
    purpose: (string-ascii 200),
    active: bool,
    citation-required: bool,
    citation-count: uint
  }
)

;; Licensee tracking
(define-map licensee-licenses
  { licensee: principal, license-index: uint }
  uint ;; license-id
)

(define-map licensee-license-count
  principal
  uint
)

;; Dataset licenses tracking
(define-map dataset-licenses
  uint ;; dataset-id
  (list 100 uint) ;; List of license IDs
)

;; Citations
(define-map citations
  uint ;; citation-id
  {
    license-id: uint,
    citation-reference: (string-ascii 200),
    citation-block: uint,
    verified: bool
  }
)

;; License citations tracking
(define-map license-citations
  uint ;; license-id
  (list 50 uint) ;; List of citation IDs
)

;; Usage analytics
(define-map license-usage
  uint ;; license-id
  {
    download-count: uint,
    last-access-block: uint,
    compliance-violations: uint
  }
)

;; Read-only functions

(define-read-only (get-license (license-id uint))
  (ok (map-get? licenses license-id))
)

(define-read-only (get-licensee-license (licensee principal) (license-index uint))
  (ok (map-get? licensee-licenses { licensee: licensee, license-index: license-index }))
)

(define-read-only (get-licensee-license-count (licensee principal))
  (ok (default-to u0 (map-get? licensee-license-count licensee)))
)

(define-read-only (get-citation (citation-id uint))
  (ok (map-get? citations citation-id))
)

(define-read-only (get-license-citations (license-id uint))
  (ok (default-to (list) (map-get? license-citations license-id)))
)

(define-read-only (get-dataset-licenses (dataset-id uint))
  (ok (default-to (list) (map-get? dataset-licenses dataset-id)))
)

(define-read-only (get-license-usage (license-id uint))
  (ok (map-get? license-usage license-id))
)

(define-read-only (get-total-licenses)
  (ok (var-get total-licenses-issued))
)

(define-read-only (get-total-revenue)
  (ok (var-get total-revenue))
)

(define-read-only (is-license-active (license-id uint))
  (let
    (
      (license (map-get? licenses license-id))
    )
    (match license
      license-data
        (ok (and
          (get active license-data)
          (or
            (is-eq (get expiration-block license-data) perpetual-duration)
            (< stacks-block-height (get expiration-block license-data))
          )
        ))
      (ok false)
    )
  )
)

;; Public functions

(define-public (purchase-license
  (dataset-id uint)
  (duration-blocks uint)
  (purpose (string-ascii 200))
  (restrictions (string-ascii 200))
  (citation-required bool)
  (provider principal)
  (price uint)
)
  (let
    (
      (licensee tx-sender)
      (new-license-id (+ (var-get license-counter) u1))
      (licensee-count (default-to u0 (map-get? licensee-license-count licensee)))
      (new-licensee-count (+ licensee-count u1))
      (expiration-block (if (is-eq duration-blocks perpetual-duration)
        perpetual-duration
        (+ stacks-block-height duration-blocks)
      ))
      (current-dataset-licenses (default-to (list) (map-get? dataset-licenses dataset-id)))
    )
    ;; Validate duration
    (asserts! (or
      (is-eq duration-blocks perpetual-duration)
      (and (>= duration-blocks min-duration-blocks) (<= duration-blocks max-duration-blocks))
    ) err-invalid-duration)
    
    ;; Transfer payment from licensee to provider
    (try! (stx-transfer? price licensee provider))
    
    ;; Create license record
    (map-set licenses new-license-id {
      dataset-id: dataset-id,
      licensee: licensee,
      provider: provider,
      license-fee: price,
      issue-block: stacks-block-height,
      expiration-block: expiration-block,
      restrictions: restrictions,
      purpose: purpose,
      active: true,
      citation-required: citation-required,
      citation-count: u0
    })
    
    ;; Update licensee tracking
    (map-set licensee-licenses
      { licensee: licensee, license-index: new-licensee-count }
      new-license-id
    )
    
    (map-set licensee-license-count licensee new-licensee-count)
    
    ;; Update dataset licenses
    (map-set dataset-licenses
      dataset-id
      (unwrap-panic (as-max-len? (append current-dataset-licenses new-license-id) u100))
    )
    
    ;; Initialize usage tracking
    (map-set license-usage new-license-id {
      download-count: u0,
      last-access-block: stacks-block-height,
      compliance-violations: u0
    })
    
    ;; Update global stats
    (var-set license-counter new-license-id)
    (var-set total-licenses-issued (+ (var-get total-licenses-issued) u1))
    (var-set total-revenue (+ (var-get total-revenue) price))
    
    (ok new-license-id)
  )
)

(define-public (register-citation
  (license-id uint)
  (citation-reference (string-ascii 200))
)
  (let
    (
      (caller tx-sender)
      (license (unwrap! (map-get? licenses license-id) err-not-found))
      (new-citation-id (+ (var-get citation-counter) u1))
      (current-citations (default-to (list) (map-get? license-citations license-id)))
    )
    ;; Verify caller is licensee or provider
    (asserts! (or
      (is-eq caller (get licensee license))
      (is-eq caller (get provider license))
    ) err-unauthorized)
    
    ;; Create citation record
    (map-set citations new-citation-id {
      license-id: license-id,
      citation-reference: citation-reference,
      citation-block: stacks-block-height,
      verified: false
    })
    
    ;; Update license citation tracking
    (map-set license-citations
      license-id
      (unwrap-panic (as-max-len? (append current-citations new-citation-id) u50))
    )
    
    ;; Update license citation count
    (map-set licenses license-id
      (merge license {
        citation-count: (+ (get citation-count license) u1)
      })
    )
    
    ;; Update global counter
    (var-set citation-counter new-citation-id)
    
    (ok new-citation-id)
  )
)

(define-public (verify-citation (citation-id uint))
  (let
    (
      (caller tx-sender)
      (citation (unwrap! (map-get? citations citation-id) err-not-found))
      (license-id (get license-id citation))
      (license (unwrap! (map-get? licenses license-id) err-not-found))
    )
    ;; Only provider can verify citations
    (asserts! (is-eq caller (get provider license)) err-unauthorized)
    
    ;; Update citation verification
    (map-set citations citation-id
      (merge citation { verified: true })
    )
    
    (ok true)
  )
)

(define-public (revoke-license (license-id uint))
  (let
    (
      (caller tx-sender)
      (license (unwrap! (map-get? licenses license-id) err-not-found))
    )
    ;; Only provider can revoke
    (asserts! (is-eq caller (get provider license)) err-unauthorized)
    
    ;; Deactivate license
    (map-set licenses license-id
      (merge license { active: false })
    )
    
    (ok true)
  )
)

(define-public (record-download (license-id uint))
  (let
    (
      (caller tx-sender)
      (license (unwrap! (map-get? licenses license-id) err-not-found))
      (usage (unwrap! (map-get? license-usage license-id) err-not-found))
    )
    ;; Verify caller is licensee
    (asserts! (is-eq caller (get licensee license)) err-unauthorized)
    
    ;; Verify license is active
    (asserts! (unwrap! (is-license-active license-id) err-license-inactive) err-license-expired)
    
    ;; Update usage stats
    (map-set license-usage license-id
      (merge usage {
        download-count: (+ (get download-count usage) u1),
        last-access-block: stacks-block-height
      })
    )
    
    (ok true)
  )
)

(define-public (report-violation (license-id uint))
  (let
    (
      (caller tx-sender)
      (license (unwrap! (map-get? licenses license-id) err-not-found))
      (usage (unwrap! (map-get? license-usage license-id) err-not-found))
    )
    ;; Only provider can report violations
    (asserts! (is-eq caller (get provider license)) err-unauthorized)
    
    ;; Increment violation count
    (map-set license-usage license-id
      (merge usage {
        compliance-violations: (+ (get compliance-violations usage) u1)
      })
    )
    
    (ok true)
  )
)

(define-public (extend-license (license-id uint) (additional-blocks uint) (extension-fee uint))
  (let
    (
      (caller tx-sender)
      (license (unwrap! (map-get? licenses license-id) err-not-found))
      (current-expiration (get expiration-block license))
      (provider (get provider license))
    )
    ;; Verify caller is licensee
    (asserts! (is-eq caller (get licensee license)) err-unauthorized)
    (asserts! (not (is-eq current-expiration perpetual-duration)) err-invalid-duration)
    
    ;; Transfer extension fee
    (try! (stx-transfer? extension-fee caller provider))
    
    ;; Update expiration
    (map-set licenses license-id
      (merge license {
        expiration-block: (+ current-expiration additional-blocks)
      })
    )
    
    ;; Update revenue
    (var-set total-revenue (+ (var-get total-revenue) extension-fee))
    
    (ok true)
  )
)

;; Calculate license compliance score
(define-read-only (get-license-compliance-score (license-id uint))
  (let
    (
      (license (unwrap! (map-get? licenses license-id) err-not-found))
      (usage (unwrap! (map-get? license-usage license-id) err-not-found))
      (citations-required (get citation-required license))
      (citation-count (get citation-count license))
      (violations (get compliance-violations usage))
    )
    ;; Simple score: 100 - (violations * 10) + (citations * 5)
    (ok (+ (- u100 (* violations u10)) (* citation-count u5)))
  )
)

;; title: license-manager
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

