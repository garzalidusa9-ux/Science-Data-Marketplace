;; Dataset Registry Contract
;; List datasets, pricing, access terms, anonymization proof

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-price (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-inactive (err u105))

;; Data Variables
(define-data-var dataset-counter uint u0)
(define-data-var provider-counter uint u0)

;; Data Maps

;; Data provider profiles
(define-map providers
  principal
  {
    registered: bool,
    total-datasets: uint,
    total-earnings: uint,
    reputation-score: uint,
    registration-block: uint
  }
)

;; Dataset records
(define-map datasets
  uint ;; dataset-id
  {
    provider: principal,
    title: (string-ascii 200),
    description: (string-ascii 500),
    category: (string-ascii 50),
    price: uint,
    access-terms: (string-ascii 200),
    anonymization-proof: (string-ascii 100),
    data-url: (optional (string-ascii 200)),
    size-bytes: uint,
    creation-block: uint,
    active: bool,
    total-licenses: uint,
    version: uint
  }
)

;; Provider dataset tracking
(define-map provider-datasets
  { provider: principal, dataset-index: uint }
  uint ;; dataset-id
)

(define-map provider-dataset-count
  principal
  uint
)

;; Category tracking
(define-map category-datasets
  (string-ascii 50)
  (list 50 uint) ;; List of dataset IDs
)

;; Read-only functions

(define-read-only (get-provider-info (provider principal))
  (ok (map-get? providers provider))
)

(define-read-only (get-dataset (dataset-id uint))
  (ok (map-get? datasets dataset-id))
)

(define-read-only (get-provider-dataset (provider principal) (dataset-index uint))
  (ok (map-get? provider-datasets { provider: provider, dataset-index: dataset-index }))
)

(define-read-only (get-provider-dataset-count (provider principal))
  (ok (default-to u0 (map-get? provider-dataset-count provider)))
)

(define-read-only (get-total-datasets)
  (ok (var-get dataset-counter))
)

(define-read-only (get-total-providers)
  (ok (var-get provider-counter))
)

(define-read-only (is-provider-registered (provider principal))
  (ok (default-to false (get registered (map-get? providers provider))))
)

(define-read-only (get-category-datasets (category (string-ascii 50)))
  (ok (default-to (list) (map-get? category-datasets category)))
)

(define-read-only (is-dataset-active (dataset-id uint))
  (let
    (
      (dataset (map-get? datasets dataset-id))
    )
    (ok (default-to false (get active dataset)))
  )
)

;; Public functions

(define-public (register-provider)
  (let
    (
      (provider tx-sender)
      (existing (map-get? providers provider))
    )
    (asserts! (is-none existing) err-already-exists)
    
    (map-set providers provider {
      registered: true,
      total-datasets: u0,
      total-earnings: u0,
      reputation-score: u100,
      registration-block: stacks-block-height
    })
    
    (var-set provider-counter (+ (var-get provider-counter) u1))
    (ok true)
  )
)

(define-public (register-dataset
  (title (string-ascii 200))
  (description (string-ascii 500))
  (category (string-ascii 50))
  (price uint)
  (access-terms (string-ascii 200))
  (anonymization-proof (string-ascii 100))
  (data-url (optional (string-ascii 200)))
  (size-bytes uint)
)
  (let
    (
      (provider tx-sender)
      (provider-data (unwrap! (map-get? providers provider) err-unauthorized))
      (new-dataset-id (+ (var-get dataset-counter) u1))
      (provider-count (default-to u0 (map-get? provider-dataset-count provider)))
      (new-provider-count (+ provider-count u1))
      (current-category-list (default-to (list) (map-get? category-datasets category)))
    )
    ;; Validate provider is registered
    (asserts! (get registered provider-data) err-unauthorized)
    (asserts! (> price u0) err-invalid-price)
    
    ;; Create dataset entry
    (map-set datasets new-dataset-id {
      provider: provider,
      title: title,
      description: description,
      category: category,
      price: price,
      access-terms: access-terms,
      anonymization-proof: anonymization-proof,
      data-url: data-url,
      size-bytes: size-bytes,
      creation-block: stacks-block-height,
      active: true,
      total-licenses: u0,
      version: u1
    })
    
    ;; Update provider dataset tracking
    (map-set provider-datasets
      { provider: provider, dataset-index: new-provider-count }
      new-dataset-id
    )
    
    (map-set provider-dataset-count provider new-provider-count)
    
    ;; Update provider profile
    (map-set providers provider
      (merge provider-data {
        total-datasets: (+ (get total-datasets provider-data) u1)
      })
    )
    
    ;; Add to category tracking
    (map-set category-datasets
      category
      (unwrap-panic (as-max-len? (append current-category-list new-dataset-id) u50))
    )
    
    ;; Update global counter
    (var-set dataset-counter new-dataset-id)
    
    (ok new-dataset-id)
  )
)

(define-public (update-dataset-price (dataset-id uint) (new-price uint))
  (let
    (
      (provider tx-sender)
      (dataset (unwrap! (map-get? datasets dataset-id) err-not-found))
    )
    ;; Verify ownership
    (asserts! (is-eq provider (get provider dataset)) err-unauthorized)
    (asserts! (> new-price u0) err-invalid-price)
    
    ;; Update price
    (map-set datasets dataset-id
      (merge dataset { price: new-price })
    )
    
    (ok true)
  )
)

(define-public (update-dataset-status (dataset-id uint) (active bool))
  (let
    (
      (provider tx-sender)
      (dataset (unwrap! (map-get? datasets dataset-id) err-not-found))
    )
    ;; Verify ownership
    (asserts! (is-eq provider (get provider dataset)) err-unauthorized)
    
    ;; Update status
    (map-set datasets dataset-id
      (merge dataset { active: active })
    )
    
    (ok true)
  )
)

(define-public (update-dataset-terms (dataset-id uint) (new-terms (string-ascii 200)))
  (let
    (
      (provider tx-sender)
      (dataset (unwrap! (map-get? datasets dataset-id) err-not-found))
    )
    ;; Verify ownership
    (asserts! (is-eq provider (get provider dataset)) err-unauthorized)
    
    ;; Update terms
    (map-set datasets dataset-id
      (merge dataset { access-terms: new-terms })
    )
    
    (ok true)
  )
)

(define-public (increment-license-count (dataset-id uint))
  (let
    (
      (dataset (unwrap! (map-get? datasets dataset-id) err-not-found))
    )
    ;; This would be called by license-manager contract in production
    ;; For now, allow anyone to increment (simplified)
    
    (map-set datasets dataset-id
      (merge dataset {
        total-licenses: (+ (get total-licenses dataset) u1)
      })
    )
    
    (ok true)
  )
)

(define-public (update-provider-earnings (provider principal) (amount uint))
  (let
    (
      (provider-data (unwrap! (map-get? providers provider) err-not-found))
    )
    ;; This would be called by license-manager contract in production
    ;; For now, allow anyone to update (simplified)
    
    (map-set providers provider
      (merge provider-data {
        total-earnings: (+ (get total-earnings provider-data) amount)
      })
    )
    
    (ok true)
  )
)

(define-public (update-dataset-version (dataset-id uint))
  (let
    (
      (provider tx-sender)
      (dataset (unwrap! (map-get? datasets dataset-id) err-not-found))
    )
    ;; Verify ownership
    (asserts! (is-eq provider (get provider dataset)) err-unauthorized)
    
    ;; Increment version
    (map-set datasets dataset-id
      (merge dataset {
        version: (+ (get version dataset) u1)
      })
    )
    
    (ok true)
  )
)

;; Calculate provider reputation based on activity
(define-read-only (calculate-provider-reputation (provider principal))
  (let
    (
      (provider-data (unwrap! (map-get? providers provider) err-not-found))
      (total-datasets (get total-datasets provider-data))
      (base-score (get reputation-score provider-data))
    )
    ;; Simple reputation: base + (datasets * 10)
    (ok (+ base-score (* total-datasets u10)))
  )
)

;; title: dataset-registry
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

