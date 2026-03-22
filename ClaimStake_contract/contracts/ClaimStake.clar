;; ClaimStake - Patent Ownership and Licensing Rights Ledger
;; Tracks patent filings, assignee history, and royalty terms in a single queryable contract.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-AUTHORIZED         (err u100))
(define-constant ERR-PATENT-NOT-FOUND       (err u101))
(define-constant ERR-PATENT-ALREADY-EXISTS  (err u102))
(define-constant ERR-LICENSE-NOT-FOUND      (err u103))
(define-constant ERR-LICENSE-ALREADY-EXISTS (err u104))
(define-constant ERR-INVALID-PARAMS         (err u105))
(define-constant ERR-PATENT-EXPIRED         (err u106))
(define-constant ERR-PATENT-NOT-ACTIVE      (err u107))
(define-constant ERR-TRANSFER-NOT-FOUND     (err u108))
(define-constant ERR-ROYALTY-NOT-DUE        (err u109))
(define-constant ERR-INSUFFICIENT-FUNDS     (err u110))
(define-constant ERR-NOT-LICENSEE           (err u111))

;; Patent status codes
(define-constant STATUS-PENDING   u0)
(define-constant STATUS-ACTIVE    u1)
(define-constant STATUS-EXPIRED   u2)
(define-constant STATUS-REVOKED   u3)
(define-constant STATUS-LICENSED  u4)

;; License type codes
(define-constant LICENSE-EXCLUSIVE     u0)
(define-constant LICENSE-NON-EXCLUSIVE u1)
(define-constant LICENSE-SUBLICENSABLE u2)

;; Max royalty in basis points (100.00%)
(define-constant MAX-ROYALTY-BPS u10000)

;; ============================================================
;; DATA VARS
;; ============================================================

(define-data-var next-patent-id   uint u1)
(define-data-var next-license-id  uint u1)
(define-data-var next-transfer-id uint u1)
(define-data-var total-royalties-collected uint u0)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Core patent record
(define-map patents
  { patent-id: uint }
  {
    title:           (string-ascii 128),
    abstract:        (string-ascii 512),
    ipc-class:       (string-ascii 32),   ;; International Patent Classification code
    filing-block:    uint,                ;; Stacks block height at filing
    grant-block:     uint,                ;; Block height when granted (0 if pending)
    expiry-block:    uint,                ;; Block height when patent expires (0 if pending)
    current-owner:   principal,
    original-filer:  principal,
    status:          uint,
    royalty-bps:     uint,                ;; Default royalty rate in basis points
    total-licenses:  uint,
    transfer-count:  uint
  }
)

;; Index: owner -> list of patent ids (stored as individual entries)
(define-map owner-patents
  { owner: principal, index: uint }
  { patent-id: uint }
)

(define-map owner-patent-count
  { owner: principal }
  { count: uint }
)

;; Assignee / ownership transfer history
(define-map transfer-history
  { transfer-id: uint }
  {
    patent-id:       uint,
    from-principal:  principal,
    to-principal:    principal,
    transfer-block:  uint,
    transfer-price:  uint,   ;; in microSTX, 0 if gifted or original filing
    notes:           (string-ascii 128)
  }
)

;; Index transfers by patent
(define-map patent-transfers
  { patent-id: uint, index: uint }
  { transfer-id: uint }
)

;; License records
(define-map licenses
  { license-id: uint }
  {
    patent-id:          uint,
    licensee:           principal,
    licensor:           principal,
    license-type:       uint,                ;; exclusive / non-exclusive / sublicensable
    royalty-bps:        uint,                ;; agreed royalty rate in basis points
    start-block:        uint,
    end-block:          uint,                ;; 0 means perpetual
    is-active:          bool,
    total-paid:         uint,
    last-payment-block: uint,
    territory:          (string-ascii 64),   ;; geographic territory or "WORLDWIDE"
    field-of-use:       (string-ascii 128)   ;; allowed field of use
  }
)

;; Index: patent -> license
(define-map patent-licenses
  { patent-id: uint, index: uint }
  { license-id: uint }
)

;; Index: licensee -> license
(define-map licensee-licenses
  { licensee: principal, index: uint }
  { license-id: uint }
)

(define-map licensee-license-count
  { licensee: principal }
  { count: uint }
)

;; Royalty payment records keyed by license-id and payment-block
(define-map royalty-payments
  { license-id: uint, payment-block: uint }
  {
    payer:        principal,
    amount:       uint,
    block-height: uint
  }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (patent-exists (patent-id uint))
  (is-some (map-get? patents { patent-id: patent-id }))
)

(define-private (get-patent-owner (patent-id uint))
  (match (map-get? patents { patent-id: patent-id })
    record (some (get current-owner record))
    none
  )
)

(define-private (is-patent-owner (patent-id uint) (caller principal))
  (match (get-patent-owner patent-id)
    owner (is-eq owner caller)
    false
  )
)

(define-private (is-patent-active-status (patent-id uint))
  (match (map-get? patents { patent-id: patent-id })
    record (or
              (is-eq (get status record) STATUS-ACTIVE)
              (is-eq (get status record) STATUS-LICENSED)
            )
    false
  )
)

(define-private (patent-not-expired (patent-id uint))
  (match (map-get? patents { patent-id: patent-id })
    record
      (let ((expiry (get expiry-block record)))
        (or (is-eq expiry u0) (< stacks-block-height expiry)))
    false
  )
)

;; Append a patent to an owner's index
(define-private (append-owner-patent (owner principal) (patent-id uint))
  (let ((current-count (default-to u0
          (get count (map-get? owner-patent-count { owner: owner })))))
    (map-set owner-patents
      { owner: owner, index: current-count }
      { patent-id: patent-id })
    (map-set owner-patent-count
      { owner: owner }
      { count: (+ current-count u1) })
  )
)

;; Append a license to a licensee's index
(define-private (append-licensee-license (licensee principal) (license-id uint))
  (let ((current-count (default-to u0
          (get count (map-get? licensee-license-count { licensee: licensee })))))
    (map-set licensee-licenses
      { licensee: licensee, index: current-count }
      { license-id: license-id })
    (map-set licensee-license-count
      { licensee: licensee }
      { count: (+ current-count u1) })
  )
)

;; ============================================================
;; PUBLIC FUNCTIONS - PATENT MANAGEMENT
;; ============================================================

;; File a new patent - any principal may file
(define-public (file-patent
    (title       (string-ascii 128))
    (abstract    (string-ascii 512))
    (ipc-class   (string-ascii 32))
    (royalty-bps uint))
  (let ((patent-id (var-get next-patent-id)))
    (asserts! (> (len title) u0)               ERR-INVALID-PARAMS)
    (asserts! (> (len abstract) u0)            ERR-INVALID-PARAMS)
    (asserts! (> (len ipc-class) u0)           ERR-INVALID-PARAMS)
    (asserts! (<= royalty-bps MAX-ROYALTY-BPS) ERR-INVALID-PARAMS)

    (map-set patents
      { patent-id: patent-id }
      {
        title:          title,
        abstract:       abstract,
        ipc-class:      ipc-class,
        filing-block:   stacks-block-height,
        grant-block:    u0,
        expiry-block:   u0,
        current-owner:  tx-sender,
        original-filer: tx-sender,
        status:         STATUS-PENDING,
        royalty-bps:    royalty-bps,
        total-licenses: u0,
        transfer-count: u0
      }
    )

    ;; Record original filing as first entry in transfer history
    (let ((transfer-id (var-get next-transfer-id)))
      (map-set transfer-history
        { transfer-id: transfer-id }
        {
          patent-id:      patent-id,
          from-principal: tx-sender,
          to-principal:   tx-sender,
          transfer-block: stacks-block-height,
          transfer-price: u0,
          notes:          "Original filing"
        }
      )
      (map-set patent-transfers
        { patent-id: patent-id, index: u0 }
        { transfer-id: transfer-id }
      )
      (var-set next-transfer-id (+ transfer-id u1))
    )

    (append-owner-patent tx-sender patent-id)
    (var-set next-patent-id (+ patent-id u1))
    (ok patent-id)
  )
)

;; Grant a pending patent - only the registry authority (contract owner) may grant
;; duration-blocks is the lifetime of the patent from this block forward
(define-public (grant-patent (patent-id uint) (duration-blocks uint))
  (begin
    (asserts! (is-contract-owner)          ERR-NOT-AUTHORIZED)
    (asserts! (patent-exists patent-id)    ERR-PATENT-NOT-FOUND)
    (asserts! (> duration-blocks u0)       ERR-INVALID-PARAMS)

    (let ((record (unwrap! (map-get? patents { patent-id: patent-id }) ERR-PATENT-NOT-FOUND)))
      (asserts! (is-eq (get status record) STATUS-PENDING) ERR-PATENT-NOT-ACTIVE)

      (map-set patents
        { patent-id: patent-id }
        (merge record {
          grant-block:  stacks-block-height,
          expiry-block: (+ stacks-block-height duration-blocks),
          status:       STATUS-ACTIVE
        })
      )
      (ok true)
    )
  )
)

;; Revoke a patent - registry authority only
(define-public (revoke-patent (patent-id uint))
  (begin
    (asserts! (is-contract-owner)       ERR-NOT-AUTHORIZED)
    (asserts! (patent-exists patent-id) ERR-PATENT-NOT-FOUND)

    (let ((record (unwrap! (map-get? patents { patent-id: patent-id }) ERR-PATENT-NOT-FOUND)))
      (map-set patents
        { patent-id: patent-id }
        (merge record { status: STATUS-REVOKED })
      )
      (ok true)
    )
  )
)

;; Mark a patent as expired - callable by anyone once the expiry block is reached
(define-public (mark-expired (patent-id uint))
  (begin
    (asserts! (patent-exists patent-id) ERR-PATENT-NOT-FOUND)
    (let ((record (unwrap! (map-get? patents { patent-id: patent-id }) ERR-PATENT-NOT-FOUND)))
      (asserts!
        (and
          (> (get expiry-block record) u0)
          (>= stacks-block-height (get expiry-block record))
        )
        ERR-INVALID-PARAMS
      )
      (map-set patents
        { patent-id: patent-id }
        (merge record { status: STATUS-EXPIRED })
      )
      (ok true)
    )
  )
)

;; Transfer patent ownership to a new principal
;; An optional STX payment is transferred to the current owner if price > 0
(define-public (transfer-patent
    (patent-id  uint)
    (new-owner  principal)
    (price-ustx uint)
    (notes      (string-ascii 128)))
  (begin
    (asserts! (patent-exists patent-id)                   ERR-PATENT-NOT-FOUND)
    (asserts! (is-patent-owner patent-id tx-sender)       ERR-NOT-AUTHORIZED)
    (asserts! (is-patent-active-status patent-id)         ERR-PATENT-NOT-ACTIVE)
    (asserts! (patent-not-expired patent-id)              ERR-PATENT-EXPIRED)
    (asserts! (not (is-eq new-owner tx-sender))           ERR-INVALID-PARAMS)

    (let (
      (record      (unwrap! (map-get? patents { patent-id: patent-id }) ERR-PATENT-NOT-FOUND))
      (transfer-id (var-get next-transfer-id))
      (xfer-count  (get transfer-count record))
    )
      ;; Transfer STX payment if price > 0
      (if (> price-ustx u0)
        (try! (stx-transfer? price-ustx tx-sender new-owner))
        true
      )

      ;; Record in transfer history
      (map-set transfer-history
        { transfer-id: transfer-id }
        {
          patent-id:      patent-id,
          from-principal: tx-sender,
          to-principal:   new-owner,
          transfer-block: stacks-block-height,
          transfer-price: price-ustx,
          notes:          notes
        }
      )
      (map-set patent-transfers
        { patent-id: patent-id, index: (+ xfer-count u1) }
        { transfer-id: transfer-id }
      )

      ;; Update patent record with new owner
      (map-set patents
        { patent-id: patent-id }
        (merge record {
          current-owner:  new-owner,
          transfer-count: (+ xfer-count u1)
        })
      )

      (append-owner-patent new-owner patent-id)
      (var-set next-transfer-id (+ transfer-id u1))
      (ok transfer-id)
    )
  )
)

;; Update the default royalty rate for a patent (owner only)
(define-public (update-royalty-rate (patent-id uint) (new-rate-bps uint))
  (begin
    (asserts! (patent-exists patent-id)             ERR-PATENT-NOT-FOUND)
    (asserts! (is-patent-owner patent-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (<= new-rate-bps MAX-ROYALTY-BPS)     ERR-INVALID-PARAMS)

    (let ((record (unwrap! (map-get? patents { patent-id: patent-id }) ERR-PATENT-NOT-FOUND)))
      (map-set patents
        { patent-id: patent-id }
        (merge record { royalty-bps: new-rate-bps })
      )
      (ok true)
    )
  )
)

;; ============================================================
;; PUBLIC FUNCTIONS - LICENSING
;; ============================================================

;; Grant a license for a patent (patent owner only)
(define-public (grant-license
    (patent-id       uint)
    (licensee        principal)
    (license-type    uint)
    (royalty-bps     uint)
    (duration-blocks uint)          ;; 0 = perpetual
    (territory       (string-ascii 64))
    (field-of-use    (string-ascii 128)))
  (begin
    (asserts! (patent-exists patent-id)                   ERR-PATENT-NOT-FOUND)
    (asserts! (is-patent-owner patent-id tx-sender)       ERR-NOT-AUTHORIZED)
    (asserts! (is-patent-active-status patent-id)         ERR-PATENT-NOT-ACTIVE)
    (asserts! (patent-not-expired patent-id)              ERR-PATENT-EXPIRED)
    (asserts! (<= royalty-bps MAX-ROYALTY-BPS)            ERR-INVALID-PARAMS)
    (asserts!
      (or (is-eq license-type LICENSE-EXCLUSIVE)
          (is-eq license-type LICENSE-NON-EXCLUSIVE)
          (is-eq license-type LICENSE-SUBLICENSABLE))
      ERR-INVALID-PARAMS
    )
    (asserts! (not (is-eq licensee tx-sender))            ERR-INVALID-PARAMS)
    (asserts! (> (len territory) u0)                      ERR-INVALID-PARAMS)
    (asserts! (> (len field-of-use) u0)                   ERR-INVALID-PARAMS)

    (let (
      (license-id (var-get next-license-id))
      (record     (unwrap! (map-get? patents { patent-id: patent-id }) ERR-PATENT-NOT-FOUND))
      (lic-count  (get total-licenses record))
      (end-block  (if (> duration-blocks u0)
                    (+ stacks-block-height duration-blocks)
                    u0))
    )
      (map-set licenses
        { license-id: license-id }
        {
          patent-id:          patent-id,
          licensee:           licensee,
          licensor:           tx-sender,
          license-type:       license-type,
          royalty-bps:        royalty-bps,
          start-block:        stacks-block-height,
          end-block:          end-block,
          is-active:          true,
          total-paid:         u0,
          last-payment-block: u0,
          territory:          territory,
          field-of-use:       field-of-use
        }
      )

      ;; Index license under patent
      (map-set patent-licenses
        { patent-id: patent-id, index: lic-count }
        { license-id: license-id }
      )

      ;; Index license under licensee
      (append-licensee-license licensee license-id)

      ;; Update patent record
      (map-set patents
        { patent-id: patent-id }
        (merge record {
          total-licenses: (+ lic-count u1),
          status:         STATUS-LICENSED
        })
      )

      (var-set next-license-id (+ license-id u1))
      (ok license-id)
    )
  )
)

;; Terminate a license early (licensor or registry authority only)
(define-public (terminate-license (license-id uint))
  (let ((lic (unwrap! (map-get? licenses { license-id: license-id }) ERR-LICENSE-NOT-FOUND)))
    (asserts!
      (or (is-eq tx-sender (get licensor lic)) (is-contract-owner))
      ERR-NOT-AUTHORIZED
    )
    (asserts! (get is-active lic) ERR-LICENSE-NOT-FOUND)

    (map-set licenses
      { license-id: license-id }
      (merge lic { is-active: false })
    )
    (ok true)
  )
)

;; Pay royalties on an active license (licensee only)
(define-public (pay-royalty (license-id uint) (amount-ustx uint))
  (begin
    (asserts! (> amount-ustx u0) ERR-INVALID-PARAMS)
    (let ((lic (unwrap! (map-get? licenses { license-id: license-id }) ERR-LICENSE-NOT-FOUND)))
      (asserts! (is-eq tx-sender (get licensee lic)) ERR-NOT-LICENSEE)
      (asserts! (get is-active lic)                  ERR-LICENSE-NOT-FOUND)

      ;; Ensure the license term has not elapsed
      (let ((end-blk (get end-block lic)))
        (asserts!
          (or (is-eq end-blk u0) (< stacks-block-height end-blk))
          ERR-PATENT-EXPIRED
        )
      )

      ;; Transfer royalty payment to licensor
      (try! (stx-transfer? amount-ustx tx-sender (get licensor lic)))

      ;; Record payment keyed by block height
      (map-set royalty-payments
        { license-id: license-id, payment-block: stacks-block-height }
        {
          payer:        tx-sender,
          amount:       amount-ustx,
          block-height: stacks-block-height
        }
      )

      ;; Update license totals
      (map-set licenses
        { license-id: license-id }
        (merge lic {
          total-paid:         (+ (get total-paid lic) amount-ustx),
          last-payment-block: stacks-block-height
        })
      )

      (var-set total-royalties-collected
        (+ (var-get total-royalties-collected) amount-ustx))

      (ok true)
    )
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

;; Get full patent record
(define-read-only (get-patent (patent-id uint))
  (map-get? patents { patent-id: patent-id })
)

;; Get patent status code
(define-read-only (get-patent-status (patent-id uint))
  (match (map-get? patents { patent-id: patent-id })
    record (ok (get status record))
    ERR-PATENT-NOT-FOUND
  )
)

;; Get current owner of a patent
(define-read-only (get-current-owner (patent-id uint))
  (match (map-get? patents { patent-id: patent-id })
    record (ok (get current-owner record))
    ERR-PATENT-NOT-FOUND
  )
)

;; Get default royalty rate for a patent (in basis points)
(define-read-only (get-royalty-rate (patent-id uint))
  (match (map-get? patents { patent-id: patent-id })
    record (ok (get royalty-bps record))
    ERR-PATENT-NOT-FOUND
  )
)

;; Get filing and grant details for a patent
(define-read-only (get-filing-details (patent-id uint))
  (match (map-get? patents { patent-id: patent-id })
    record (ok {
      filing-block:   (get filing-block record),
      grant-block:    (get grant-block record),
      expiry-block:   (get expiry-block record),
      original-filer: (get original-filer record)
    })
    ERR-PATENT-NOT-FOUND
  )
)

;; Returns true if patent is active (or licensed) and not expired
(define-read-only (is-valid-patent (patent-id uint))
  (match (map-get? patents { patent-id: patent-id })
    record
      (let (
        (expiry (get expiry-block record))
        (status (get status record))
      )
        (ok (and
          (or (is-eq status STATUS-ACTIVE) (is-eq status STATUS-LICENSED))
          (or (is-eq expiry u0) (< stacks-block-height expiry))
        ))
      )
    ERR-PATENT-NOT-FOUND
  )
)

;; Get a transfer record by transfer-id
(define-read-only (get-transfer (transfer-id uint))
  (map-get? transfer-history { transfer-id: transfer-id })
)

;; Get the transfer-id at a given position in a patent's history
(define-read-only (get-patent-transfer-at (patent-id uint) (index uint))
  (map-get? patent-transfers { patent-id: patent-id, index: index })
)

;; Get total number of ownership transfers for a patent
(define-read-only (get-transfer-count (patent-id uint))
  (match (map-get? patents { patent-id: patent-id })
    record (ok (get transfer-count record))
    ERR-PATENT-NOT-FOUND
  )
)

;; Get full license record
(define-read-only (get-license (license-id uint))
  (map-get? licenses { license-id: license-id })
)

;; Get license-id at a given position in a patent's license list
(define-read-only (get-patent-license-at (patent-id uint) (index uint))
  (map-get? patent-licenses { patent-id: patent-id, index: index })
)

;; Get total number of licenses issued for a patent
(define-read-only (get-patent-license-count (patent-id uint))
  (match (map-get? patents { patent-id: patent-id })
    record (ok (get total-licenses record))
    ERR-PATENT-NOT-FOUND
  )
)

;; Get license-id at a given position in a licensee's license list
(define-read-only (get-licensee-license-at (licensee principal) (index uint))
  (map-get? licensee-licenses { licensee: licensee, index: index })
)

;; Get total licenses held by a licensee
(define-read-only (get-licensee-license-count (licensee principal))
  (ok (default-to u0 (get count (map-get? licensee-license-count { licensee: licensee }))))
)

;; Get total patents filed or owned (ever) by a principal
(define-read-only (get-owner-patent-count (owner principal))
  (ok (default-to u0 (get count (map-get? owner-patent-count { owner: owner }))))
)

;; Get patent-id at a given position in an owner's patent list
(define-read-only (get-owner-patent-at (owner principal) (index uint))
  (map-get? owner-patents { owner: owner, index: index })
)

;; Get royalty payment record for a specific license at a given block height
(define-read-only (get-royalty-payment (license-id uint) (payment-block uint))
  (map-get? royalty-payments { license-id: license-id, payment-block: payment-block })
)

;; Get total royalties paid under a specific license
(define-read-only (get-license-total-paid (license-id uint))
  (match (map-get? licenses { license-id: license-id })
    lic (ok (get total-paid lic))
    ERR-LICENSE-NOT-FOUND
  )
)

;; Get cumulative royalties collected across the entire registry
(define-read-only (get-total-royalties-collected)
  (ok (var-get total-royalties-collected))
)

;; Get the next patent-id that will be assigned (useful for enumeration)
(define-read-only (get-next-patent-id)
  (ok (var-get next-patent-id))
)

;; Get the next license-id that will be assigned
(define-read-only (get-next-license-id)
  (ok (var-get next-license-id))
)

;; Returns true if the license is active and within its valid term
(define-read-only (is-license-valid (license-id uint))
  (match (map-get? licenses { license-id: license-id })
    lic
      (let ((end-blk (get end-block lic)))
        (ok (and
          (get is-active lic)
          (or (is-eq end-blk u0) (< stacks-block-height end-blk))
        ))
      )
    ERR-LICENSE-NOT-FOUND
  )
)

;; Get the registry authority (contract deployer)
(define-read-only (get-contract-owner)
  (ok CONTRACT-OWNER)
)
