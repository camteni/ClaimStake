# ClaimStake

A patent ownership and licensing rights ledger built on the Stacks blockchain. ClaimStake records patent filings, tracks full assignee history, manages licensing agreements, and handles royalty payments in a single queryable Clarity smart contract. All data is permanently stored on-chain and verifiable without relying on any external authority.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Status and License Type Codes](#status-and-license-type-codes)
- [Error Codes](#error-codes)
- [Contract Functions](#contract-functions)
  - [Patent Management](#patent-management)
  - [Licensing](#licensing)
  - [Read-Only Queries](#read-only-queries)
- [Data Structures](#data-structures)
- [Installation](#installation)
- [Deployment](#deployment)
- [Usage Examples](#usage-examples)
- [Security Considerations](#security-considerations)

---

## Overview

ClaimStake replaces traditional off-chain patent registries with an on-chain ledger. Any principal can file a patent. A designated registry authority (the contract deployer) grants or revokes patents. Patent owners may transfer ownership with optional STX payment and issue licenses with configurable royalty terms. Licensees pay royalties directly through the contract, and every payment is recorded on-chain.

---

## Features

- **Patent filing** — Any Stacks principal can file a patent with title, abstract, IPC classification, and a default royalty rate.
- **Registry authority** — The contract deployer acts as the granting authority, approving or revoking patents.
- **Full transfer history** — Every ownership change, including the original filing, is stored in an immutable transfer log.
- **Flexible licensing** — Patent owners issue exclusive, non-exclusive, or sublicensable licenses with custom royalty rates, territories, fields of use, and optional expiry blocks.
- **On-chain royalty payments** — Licensees pay royalties in microSTX directly through the contract; all payments are recorded per license and per block.
- **Global registry statistics** — Cumulative royalties collected across the entire registry are tracked in a single queryable variable.
- **Enumerable indexes** — Patents are indexed by owner, licenses by licensee and patent, and transfers by patent, enabling full enumeration without off-chain databases.

---

## Status and License Type Codes

### Patent Status

| Constant | Value | Meaning |
|---|---|---|
| `STATUS-PENDING` | `0` | Filed but not yet granted |
| `STATUS-ACTIVE` | `1` | Granted and within its valid term |
| `STATUS-EXPIRED` | `2` | Past its expiry block |
| `STATUS-REVOKED` | `3` | Revoked by the registry authority |
| `STATUS-LICENSED` | `4` | Active and has at least one license issued |

### License Type

| Constant | Value | Meaning |
|---|---|---|
| `LICENSE-EXCLUSIVE` | `0` | Exclusive license granted to a single licensee |
| `LICENSE-NON-EXCLUSIVE` | `1` | Non-exclusive; multiple licensees permitted |
| `LICENSE-SUBLICENSABLE` | `2` | Licensee may sublicense the rights further |

---

## Error Codes

| Code | Value | Trigger Condition |
|---|---|---|
| `ERR-NOT-AUTHORIZED` | `u100` | Caller does not have permission for the operation |
| `ERR-PATENT-NOT-FOUND` | `u101` | Patent ID does not exist in the registry |
| `ERR-PATENT-ALREADY-EXISTS` | `u102` | Reserved for duplicate-detection extensions |
| `ERR-LICENSE-NOT-FOUND` | `u103` | License ID does not exist or is inactive |
| `ERR-LICENSE-ALREADY-EXISTS` | `u104` | Reserved for duplicate-detection extensions |
| `ERR-INVALID-PARAMS` | `u105` | One or more arguments failed validation |
| `ERR-PATENT-EXPIRED` | `u106` | Patent or license term has elapsed |
| `ERR-PATENT-NOT-ACTIVE` | `u107` | Patent is not in an active or licensed state |
| `ERR-TRANSFER-NOT-FOUND` | `u108` | Transfer record does not exist |
| `ERR-ROYALTY-NOT-DUE` | `u109` | Reserved for scheduled payment extensions |
| `ERR-INSUFFICIENT-FUNDS` | `u110` | Caller lacks sufficient STX for the operation |
| `ERR-NOT-LICENSEE` | `u111` | Caller is not the licensee on the specified license |

---

## Contract Functions

### Patent Management

---

#### `file-patent`

```
(file-patent (title (string-ascii 128)) (abstract (string-ascii 512)) (ipc-class (string-ascii 32)) (royalty-bps uint))
```

Files a new patent on-chain. Any principal may call this function. The patent is created in `STATUS-PENDING` state and will not be active until granted by the registry authority.

| Parameter | Type | Description |
|---|---|---|
| `title` | `string-ascii 128` | Human-readable patent title |
| `abstract` | `string-ascii 512` | Brief description of the invention |
| `ipc-class` | `string-ascii 32` | International Patent Classification code (e.g., `H04L 9/00`) |
| `royalty-bps` | `uint` | Default royalty rate in basis points (1 bps = 0.01%; max 10000) |

Returns `(ok uint)` with the newly assigned patent ID, or an error.

---

#### `grant-patent`

```
(grant-patent (patent-id uint) (duration-blocks uint))
```

Grants a pending patent and sets its expiry block. Callable by the registry authority only.

| Parameter | Type | Description |
|---|---|---|
| `patent-id` | `uint` | ID of the patent to grant |
| `duration-blocks` | `uint` | Number of Stacks blocks from the current height until expiry |

Returns `(ok true)` on success.

---

#### `revoke-patent`

```
(revoke-patent (patent-id uint))
```

Revokes a patent, setting its status to `STATUS-REVOKED`. Callable by the registry authority only. Revocation is permanent and cannot be undone through this contract.

| Parameter | Type | Description |
|---|---|---|
| `patent-id` | `uint` | ID of the patent to revoke |

Returns `(ok true)` on success.

---

#### `mark-expired`

```
(mark-expired (patent-id uint))
```

Marks a patent as `STATUS-EXPIRED` once its `expiry-block` has been reached. Callable by any principal, enabling permissionless expiry enforcement.

| Parameter | Type | Description |
|---|---|---|
| `patent-id` | `uint` | ID of the patent to expire |

Returns `(ok true)` on success.

---

#### `transfer-patent`

```
(transfer-patent (patent-id uint) (new-owner principal) (price-ustx uint) (notes (string-ascii 128)))
```

Transfers ownership of an active patent to a new principal. If `price-ustx` is greater than zero, the corresponding amount of microSTX is transferred from the caller to the current owner before the ownership record is updated. The transfer is recorded in the immutable assignee history.

| Parameter | Type | Description |
|---|---|---|
| `patent-id` | `uint` | ID of the patent to transfer |
| `new-owner` | `principal` | Stacks address of the incoming owner |
| `price-ustx` | `uint` | Sale price in microSTX; use `0` for a gift or assignment |
| `notes` | `string-ascii 128` | Free-text notes recorded in the transfer history |

Returns `(ok uint)` with the newly assigned transfer ID.

---

#### `update-royalty-rate`

```
(update-royalty-rate (patent-id uint) (new-rate-bps uint))
```

Updates the default royalty rate stored on the patent record. This does not retroactively change the terms of existing licenses. Callable by the current patent owner only.

| Parameter | Type | Description |
|---|---|---|
| `patent-id` | `uint` | ID of the patent to update |
| `new-rate-bps` | `uint` | New royalty rate in basis points (max 10000) |

Returns `(ok true)` on success.

---

### Licensing

---

#### `grant-license`

```
(grant-license (patent-id uint) (licensee principal) (license-type uint) (royalty-bps uint) (duration-blocks uint) (territory (string-ascii 64)) (field-of-use (string-ascii 128)))
```

Issues a license on an active patent. Only the current patent owner may call this function. Passing `0` for `duration-blocks` creates a perpetual license with no expiry. The patent status is updated to `STATUS-LICENSED`.

| Parameter | Type | Description |
|---|---|---|
| `patent-id` | `uint` | ID of the patent to license |
| `licensee` | `principal` | Stacks address of the incoming licensee |
| `license-type` | `uint` | `0` exclusive, `1` non-exclusive, `2` sublicensable |
| `royalty-bps` | `uint` | Agreed royalty rate in basis points (max 10000) |
| `duration-blocks` | `uint` | License term in blocks; `0` for perpetual |
| `territory` | `string-ascii 64` | Geographic territory (e.g., `US`, `EU`, `WORLDWIDE`) |
| `field-of-use` | `string-ascii 128` | Permitted field of use (e.g., `Semiconductor manufacturing`) |

Returns `(ok uint)` with the newly assigned license ID.

---

#### `terminate-license`

```
(terminate-license (license-id uint))
```

Deactivates a license before its natural expiry. Callable by the licensor (patent owner at the time of grant) or the registry authority.

| Parameter | Type | Description |
|---|---|---|
| `license-id` | `uint` | ID of the license to terminate |

Returns `(ok true)` on success.

---

#### `pay-royalty`

```
(pay-royalty (license-id uint) (amount-ustx uint))
```

Sends a royalty payment in microSTX to the licensor under an active license. Callable by the licensee only. The payment is recorded on-chain keyed by the current block height, and the license's cumulative `total-paid` and global `total-royalties-collected` counters are updated.

| Parameter | Type | Description |
|---|---|---|
| `license-id` | `uint` | ID of the license being paid under |
| `amount-ustx` | `uint` | Payment amount in microSTX (must be greater than zero) |

Returns `(ok true)` on success.

---

### Read-Only Queries

All read-only functions are free to call and do not require a transaction.

---

#### Patent Queries

| Function | Parameters | Returns | Description |
|---|---|---|---|
| `get-patent` | `(patent-id uint)` | `(optional patent-record)` | Full patent record including all fields |
| `get-patent-status` | `(patent-id uint)` | `(response uint uint)` | Current status code of the patent |
| `get-current-owner` | `(patent-id uint)` | `(response principal uint)` | Current owner principal |
| `get-royalty-rate` | `(patent-id uint)` | `(response uint uint)` | Default royalty rate in basis points |
| `get-filing-details` | `(patent-id uint)` | `(response {...} uint)` | Filing block, grant block, expiry block, original filer |
| `is-valid-patent` | `(patent-id uint)` | `(response bool uint)` | True if patent is active/licensed and not expired |
| `get-next-patent-id` | none | `(response uint uint)` | Next patent ID to be assigned |

---

#### Transfer History Queries

| Function | Parameters | Returns | Description |
|---|---|---|---|
| `get-transfer` | `(transfer-id uint)` | `(optional transfer-record)` | Full transfer record including price and notes |
| `get-patent-transfer-at` | `(patent-id uint) (index uint)` | `(optional {transfer-id uint})` | Transfer ID at a given position in the patent's history |
| `get-transfer-count` | `(patent-id uint)` | `(response uint uint)` | Total number of ownership transfers for a patent |

---

#### Ownership Index Queries

| Function | Parameters | Returns | Description |
|---|---|---|---|
| `get-owner-patent-count` | `(owner principal)` | `(response uint uint)` | Total patents ever filed or received by a principal |
| `get-owner-patent-at` | `(owner principal) (index uint)` | `(optional {patent-id uint})` | Patent ID at a given position in the owner's list |

---

#### License Queries

| Function | Parameters | Returns | Description |
|---|---|---|---|
| `get-license` | `(license-id uint)` | `(optional license-record)` | Full license record |
| `get-patent-license-at` | `(patent-id uint) (index uint)` | `(optional {license-id uint})` | License ID at a given position in the patent's license list |
| `get-patent-license-count` | `(patent-id uint)` | `(response uint uint)` | Total licenses issued for a patent |
| `get-licensee-license-at` | `(licensee principal) (index uint)` | `(optional {license-id uint})` | License ID at a given position in the licensee's list |
| `get-licensee-license-count` | `(licensee principal)` | `(response uint uint)` | Total licenses held by a licensee |
| `is-license-valid` | `(license-id uint)` | `(response bool uint)` | True if license is active and within its term |
| `get-next-license-id` | none | `(response uint uint)` | Next license ID to be assigned |

---

#### Royalty Queries

| Function | Parameters | Returns | Description |
|---|---|---|---|
| `get-royalty-payment` | `(license-id uint) (payment-block uint)` | `(optional payment-record)` | Payment record for a specific license at a given block |
| `get-license-total-paid` | `(license-id uint)` | `(response uint uint)` | Cumulative microSTX paid under a license |
| `get-total-royalties-collected` | none | `(response uint uint)` | Cumulative microSTX collected across all licenses |

---

#### Registry Queries

| Function | Parameters | Returns | Description |
|---|---|---|---|
| `get-contract-owner` | none | `(response principal uint)` | Address of the registry authority |

---

## Data Structures

### Patent Record

```
{
  title:           string-ascii 128,
  abstract:        string-ascii 512,
  ipc-class:       string-ascii 32,
  filing-block:    uint,
  grant-block:     uint,
  expiry-block:    uint,
  current-owner:   principal,
  original-filer:  principal,
  status:          uint,
  royalty-bps:     uint,
  total-licenses:  uint,
  transfer-count:  uint
}
```

### Transfer Record

```
{
  patent-id:       uint,
  from-principal:  principal,
  to-principal:    principal,
  transfer-block:  uint,
  transfer-price:  uint,
  notes:           string-ascii 128
}
```

### License Record

```
{
  patent-id:          uint,
  licensee:           principal,
  licensor:           principal,
  license-type:       uint,
  royalty-bps:        uint,
  start-block:        uint,
  end-block:          uint,
  is-active:          bool,
  total-paid:         uint,
  last-payment-block: uint,
  territory:          string-ascii 64,
  field-of-use:       string-ascii 128
}
```

### Royalty Payment Record

```
{
  payer:        principal,
  amount:       uint,
  block-height: uint
}
```

---

## Installation

ClaimStake is developed and tested with [Clarinet](https://github.com/hirosystems/clarinet), the Clarity development toolchain by Hiro Systems.

**Prerequisites**

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0.0 or later
- [Node.js](https://nodejs.org/) v18 or later (optional, for test runners)
- [Stacks CLI](https://github.com/hirosystems/stacks.js) (optional, for mainnet deployment)

**Install Clarinet**

```bash
# macOS via Homebrew
brew install clarinet

# Linux / macOS via installer script
curl -L https://github.com/hirosystems/clarinet/releases/latest/download/clarinet-linux-x64.tar.gz | tar xz
sudo mv clarinet /usr/local/bin
```

**Clone the repository**

```bash
git clone https://github.com/your-org/claimstake.git
cd claimstake
```

**Verify the setup**

```bash
clarinet check
```

This will parse all Clarity files and confirm there are no syntax errors.

---

## Deployment

### Local Development (Clarinet Console)

Start an in-memory Stacks blockchain and interact with the contract interactively:

```bash
clarinet console
```

Inside the console, deploy the contract and call functions:

```clarity
;; File a patent
(contract-call? .claimstake file-patent "Distributed Ledger Patent" "A system for decentralized record keeping" "G06F 21/00" u500)

;; Grant the patent (as contract owner, block duration ~52560 = approx 1 year)
(contract-call? .claimstake grant-patent u1 u52560)

;; Issue a license
(contract-call? .claimstake grant-license u1 'ST2CY5V39NHDPWSXMW9QDT3HC3GD6Q6XX4CFRK9AG u1 u300 u26280 "WORLDWIDE" "Software services")
```

### Running Tests

```bash
clarinet test
```

### Testnet Deployment

1. Generate or import a Stacks testnet account:

```bash
stx make_keychain -t
```

2. Fund the account using the [Stacks testnet faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

3. Deploy the contract:

```bash
clarinet deployments apply --testnet
```

Or deploy directly with the Stacks CLI:

```bash
stx deploy_contract claimstake.clar claimstake 2000 0 <private-key> -t
```

### Mainnet Deployment

1. Ensure your deployer wallet holds sufficient STX to cover the deployment fee.

2. Review and update `Clarinet.toml` with your deployment configuration.

3. Generate a deployment plan:

```bash
clarinet deployments generate --mainnet
```

4. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

After deployment, the deployer address becomes the permanent `CONTRACT-OWNER` (registry authority). This address is the only principal authorized to call `grant-patent` and `revoke-patent`.

---

## Usage Examples

### Full Lifecycle: File, Grant, License, Pay

```clarity
;; 1. Alice files a patent
(contract-call? .claimstake file-patent
  "Adaptive Neural Mesh Compiler"
  "A compiler architecture that adapts neural network graphs to target hardware meshes at compile time."
  "G06N 3/04"
  u750)
;; Returns (ok u1)

;; 2. Registry authority grants the patent for approximately 20 years (1,051,200 blocks)
(contract-call? .claimstake grant-patent u1 u1051200)
;; Returns (ok true)

;; 3. Alice grants a non-exclusive license to Bob
(contract-call? .claimstake grant-license
  u1
  'ST2JHG361ZXG51QTKY2NQCVBPPRRE2KZB1HR05NNC
  u1
  u500
  u105120
  "WORLDWIDE"
  "Semiconductor design automation")
;; Returns (ok u1)

;; 4. Bob pays a royalty under license u1
(contract-call? .claimstake pay-royalty u1 u5000000)
;; Returns (ok true)

;; 5. Query cumulative royalties paid under the license
(contract-call? .claimstake get-license-total-paid u1)
;; Returns (ok u5000000)
```

### Transferring Patent Ownership

```clarity
;; Alice transfers patent u1 to Carol for 100 STX (100,000,000 microSTX)
(contract-call? .claimstake transfer-patent
  u1
  'ST2REHHS5J3CERCRBEPMGH7921Q6PYKAADT7JP2VB
  u100000000
  "Acquisition as part of portfolio deal Q1 2026")
;; Returns (ok u2)  -- transfer-id u2
```

### Querying the Assignee History

```clarity
;; Get the second entry in patent u1's transfer history (index u1)
(contract-call? .claimstake get-patent-transfer-at u1 u1)
;; Returns (some {transfer-id: u2})

(contract-call? .claimstake get-transfer u2)
;; Returns the full transfer record with price and notes
```

---

## Security Considerations

- **Registry authority key management** — The `CONTRACT-OWNER` constant is set to `tx-sender` at deployment time and cannot be changed after the contract is deployed. The deployer's private key must be secured carefully, as it is the only key that can grant or revoke patents.
- **Royalty basis points** — Royalty rates are expressed in basis points with a hard ceiling of `10000` (100%). Input validation is enforced in every function that accepts a `royalty-bps` parameter.
- **Transfer price flow** — In `transfer-patent`, the STX payment flows from the caller (seller) to the new owner, not the reverse. Ensure the intended price direction matches your off-chain agreements before calling.
- **Perpetual licenses** — A license with `end-block = 0` never expires. The licensor retains the ability to terminate such a license explicitly via `terminate-license`.
- **Block-height-keyed royalty payments** — `royalty-payments` is keyed by `(license-id, payment-block)`. If two royalty payments occur in the same block for the same license, the second will overwrite the first in the map. Off-chain indexing of `pay-royalty` events is recommended if sub-block payment granularity is required.
- **Owner index append-only** — The `owner-patents` index records every principal that has ever held a patent, not only the current owner. Callers should use `get-current-owner` to verify the active owner rather than relying solely on index enumeration.