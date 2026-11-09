<!--
Sync Impact Report
- Version change: N/A (uninitialized template) -> 1.0.0
- Modified principles:
  - [PRINCIPLE_1_NAME] -> I. Simplicity & Automation
  - [PRINCIPLE_2_NAME] -> II. Test-First & Verification (NON-NEGOTIABLE)
  - [PRINCIPLE_3_NAME] -> III. Auditability & Observability
  - [PRINCIPLE_4_NAME] -> IV. Offline/Air-Gapped Root CA Support
- Added sections:
  - Security & Operational Constraints (replacing [SECTION_2_NAME])
  - Development Workflow & Quality Gates (replacing [SECTION_3_NAME])
- Removed sections:
  - [PRINCIPLE_5_NAME] (consolidated to 4 user-selected core principles)
- Templates requiring updates:
  - .specify/templates/plan-template.md (✅ compatible via runtime Constitution Check)
  - .specify/templates/spec-template.md (✅ compatible)
  - .specify/templates/tasks-template.md (✅ compatible)
- Follow-up TODOs: None
-->
# homeCA Constitution

## Core Principles

### I. Simplicity & Automation
All Certificate Authority (CA) operations MUST be exposed through deterministic, scriptable CLI
or declarative interfaces. Workflows for initialization, certificate issuance, renewal, and
revocation MUST be reproducible without manual file editing. External runtime dependencies MUST
be kept to an absolute minimum to reduce attack surface and operational fragility.

**Rationale**: A home CA is used intermittently for administrative operations; complex or manual
procedures lead to human error, inconsistent certificate profiles, and unmaintainable infrastructure.

### II. Test-First & Verification (NON-NEGOTIABLE)
Test-Driven Development (TDD) is mandatory for all CA logic and certificate lifecycle operations.
Automated tests MUST be written and verified to fail before implementation begins. Every feature
affecting certificate generation, signing, renewal, or revocation MUST include automated verification
of X.509 extensions, key usage constraints, certificate chain validation, and revocation status.

**Rationale**: Cryptographic and X.509 configuration bugs often fail silently until clients reject
certificates in production. Automated verification guarantees conformance before deployment.

### III. Auditability & Observability
Every state-changing CA operation—including root/intermediate initialization, certificate signing,
renewal, and revocation—MUST emit structured, timestamped audit logs recording the serial number,
subject, issuer, validity period, and action outcome. Certificate inventory and revocation state
MUST be stored in human-inspectable, version-controllable, or easily exportable formats.

**Rationale**: Maintaining trust in a PKI requires complete visibility into every certificate ever
issued or revoked, enabling rapid incident response and expiration tracking.

### IV. Offline/Air-Gapped Root CA Support
The architecture MUST enforce a strict separation between the Root CA and Intermediate Issuing
CA roles. Root CA private keys MUST be designed to operate completely offline (air-gapped) and
MUST only be used to sign intermediate CA certificates and Root Certificate Revocation Lists (CRLs).
Day-to-day leaf certificate issuance MUST be performed exclusively by an Intermediate Issuing CA.

**Rationale**: Isolating the Root CA private key offline ensures that a compromise of the active
issuing environment does not compromise the root of trust deployed across client devices.

## Security & Operational Constraints

- **Stack Agnosticism**: This constitution is language- and tool-agnostic. Specific technology
  stack choices, cryptographic libraries, and backing tools MUST be defined and justified within
  individual feature specifications (`spec.md`) and implementation plans (`plan.md`).
- **Private Key Protection**: Private keys MUST NEVER be committed to version control, written to
  world-readable files, or emitted in logs or standard output. File permissions for private key
  material MUST be enforced programmatically (e.g., `0600` or stricter).
- **Cryptographic Defaults**: Certificate profiles MUST enforce modern cryptographic algorithms
  and sane validity bounds (e.g., SHA-256 or stronger signatures, RSA >= 2048-bit or ECDSA P-256 /
  Ed25519 keys, and leaf certificate validity periods compliant with modern browser/OS limits).

## Development Workflow & Quality Gates

- **Spec Kit Workflow**: All features and changes MUST follow the progressive Spec Kit lifecycle:
  Specification (`/speckit-specify`) -> Implementation Plan (`/speckit-plan`) -> Tasks
  (`/speckit-tasks`) -> Implementation (`/speckit-implement`).
- **Constitution Check Gate**: Every `plan.md` MUST evaluate compliance against the four Core
  Principles and Security & Operational Constraints before implementation starts.
- **Verification Gate**: Pull requests and commits implementing functional changes MUST pass all
  automated unit and integration tests, including certificate chain validation tests, prior to merge.

## Governance

This Constitution supersedes all other informal practices and conventions within the `homeCA`
repository.

- **Amendment Procedure**: Any proposed change to principles, constraints, or governance MUST be
  documented in `.specify/memory/constitution.md` accompanied by a Sync Impact Report and rationale.
- **Versioning Policy**: The constitution version follows Semantic Versioning (`MAJOR.MINOR.PATCH`):
  - **MAJOR**: Backward-incompatible governance changes, principle removals, or redefinitions.
  - **MINOR**: Addition of a new principle or section, or materially expanded guidance.
  - **PATCH**: Clarifications, wording improvements, typo fixes, or non-semantic refinements.
- **Compliance Review**: All feature specifications, plans, task breakdowns, and code reviews MUST
  verify compliance with this constitution. Any deviation or added complexity MUST be explicitly
  justified in the feature's `plan.md` Complexity Tracking table.

**Version**: 1.0.0 | **Ratified**: 2026-11-08 | **Last Amended**: 2026-11-08
