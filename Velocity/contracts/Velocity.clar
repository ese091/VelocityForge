;; VelocityForge - Decentralized Professional Services Ecosystem
;; A blockchain-powered platform for autonomous talent orchestration and dispute arbitration

;; Constants
(define-constant PROTOCOL_GUARDIAN tx-sender)
(define-constant ERR_ACCESS_DENIED (err u200))
(define-constant ERR_ENTITY_MISSING (err u201))
(define-constant ERR_INVALID_PARAMETERS (err u202))
(define-constant ERR_DUPLICATE_ENTRY (err u203))
(define-constant ERR_STATE_VIOLATION (err u204))
(define-constant ERR_INSUFFICIENT_COLLATERAL (err u205))
(define-constant ERR_ARBITRATION_EXPIRED (err u206))

;; Protocol Variables
(define-data-var minimum-arbitrator-bond uint u1500000) ;; 1.5 STX minimum
(define-data-var arbitration-window uint u1152) ;; ~8 days in blocks
(define-data-var arbitrator-compensation-rate uint u12) ;; 12%

;; Core Data Structures
(define-map talent-registry
    principal
    {
        credibility-index: uint,
        engagements-fulfilled: uint,
        total-value-delivered: uint,
        arbitrations-prevailed: uint,
        arbitrations-defeated: uint,
        operational-status: bool,
    }
)

(define-map patron-registry
    principal
    {
        initiatives-launched: uint,
        capital-deployed: uint,
        credibility-index: uint,
        operational-status: bool,
    }
)

(define-map engagement-ledger
    uint
    {
        patron: principal,
        talent: principal,
        compensation: uint,
        scope-definition: (string-ascii 500),
        execution-state: (string-ascii 20), ;; "proposed", "executing", "delivered", "contested"
        initiated-at: uint,
        delivered-at: (optional uint),
        contested-at: (optional uint),
    }
)

(define-map performance-assessments
    uint
    {
        patron-evaluation: uint,
        talent-evaluation: uint,
        patron-commentary: (string-ascii 500),
        talent-commentary: (string-ascii 500),
        assessed-at: uint,
    }
)

(define-map arbitration-proceedings
    uint
    {
        engagement-reference: uint,
        petitioner: principal,
        grievance-statement: (string-ascii 500),
        proceeding-state: (string-ascii 20), ;; "initiated", "deliberating", "concluded"
        commenced-at: uint,
        verdict-deadline: uint,
        arbitrator-panel: (list 5 principal),
        patron-advocates: uint,
        talent-advocates: uint,
        verdict-beneficiary: (optional principal),
    }
)

(define-map arbitrator-commitments
    {
        proceeding-id: uint,
        arbitrator: principal,
    }
    {
        bond-amount: uint,
        verdict: (optional bool),
    } ;; true = patron, false = talent
)

;; Sequential Identifiers
(define-data-var next-engagement-id uint u1)
(define-data-var next-proceeding-id uint u1)

;; Public Interface Functions

;; Talent onboarding
(define-public (register-as-talent)
    (let ((registrant tx-sender))
        (asserts! (is-none (map-get? talent-registry registrant))
            ERR_DUPLICATE_ENTRY
        )
        (ok (map-set talent-registry registrant {
            credibility-index: u100,
            engagements-fulfilled: u0,
            total-value-delivered: u0,
            arbitrations-prevailed: u0,
            arbitrations-defeated: u0,
            operational-status: true,
        }))
    )
)

;; Patron onboarding
(define-public (register-as-patron)
    (let ((registrant tx-sender))
        (asserts! (is-none (map-get? patron-registry registrant))
            ERR_DUPLICATE_ENTRY
        )
        (ok (map-set patron-registry registrant {
            initiatives-launched: u0,
            capital-deployed: u0,
            credibility-index: u100,
            operational-status: true,
        }))
    )
)

;; Initialize engagement
(define-public (propose-engagement
        (talent principal)
        (compensation uint)
        (scope-definition (string-ascii 500))
    )
    (let (
            (engagement-id (var-get next-engagement-id))
            (patron tx-sender)
        )
        (asserts! (> compensation u0) ERR_INVALID_PARAMETERS)
        (asserts! (is-some (map-get? patron-registry patron)) ERR_ACCESS_DENIED)
        (asserts! (is-some (map-get? talent-registry talent)) ERR_ENTITY_MISSING)

        ;; Lock compensation in escrow
        (try! (stx-transfer? compensation patron (as-contract tx-sender)))

        ;; Record engagement
        (map-set engagement-ledger engagement-id {
            patron: patron,
            talent: talent,
            compensation: compensation,
            scope-definition: scope-definition,
            execution-state: "proposed",
            initiated-at: block-height,
            delivered-at: none,
            contested-at: none,
        })

        ;; Update patron metrics
        (match (map-get? patron-registry patron)
            patron-data (map-set patron-registry patron
                (merge patron-data { initiatives-launched: (+ (get initiatives-launched patron-data) u1) })
            )
            false
        )

        ;; Increment engagement counter
        (var-set next-engagement-id (+ engagement-id u1))
        (ok engagement-id)
    )
)

;; Talent accepts engagement
(define-public (commence-engagement (engagement-id uint))
    (let (
            (talent tx-sender)
            (engagement-data (unwrap! (map-get? engagement-ledger engagement-id)
                ERR_ENTITY_MISSING
            ))
        )
        (asserts! (is-eq talent (get talent engagement-data)) ERR_ACCESS_DENIED)
        (asserts! (is-eq (get execution-state engagement-data) "proposed")
            ERR_STATE_VIOLATION
        )

        (ok (map-set engagement-ledger engagement-id
            (merge engagement-data { execution-state: "executing" })
        ))
    )
)

;; Finalize engagement and release payment
(define-public (finalize-engagement (engagement-id uint))
    (let (
            (patron tx-sender)
            (engagement-data (unwrap! (map-get? engagement-ledger engagement-id)
                ERR_ENTITY_MISSING
            ))
            (talent (get talent engagement-data))
            (compensation (get compensation engagement-data))
        )
        (asserts! (is-eq patron (get patron engagement-data)) ERR_ACCESS_DENIED)
        (asserts! (is-eq (get execution-state engagement-data) "executing")
            ERR_STATE_VIOLATION
        )

        ;; Release payment to talent
        (try! (as-contract (stx-transfer? compensation tx-sender talent)))

        ;; Update engagement status
        (map-set engagement-ledger engagement-id
            (merge engagement-data {
                execution-state: "delivered",
                delivered-at: (some block-height),
            })
        )

        ;; Update talent metrics
        (match (map-get? talent-registry talent)
            talent-data (map-set talent-registry talent
                (merge talent-data {
                    engagements-fulfilled: (+ (get engagements-fulfilled talent-data) u1),
                    total-value-delivered: (+ (get total-value-delivered talent-data) compensation),
                    credibility-index: (+ (get credibility-index talent-data) u7),
                })
            )
            false
        )

        ;; Update patron metrics
        (match (map-get? patron-registry patron)
            patron-data (map-set patron-registry patron
                (merge patron-data { capital-deployed: (+ (get capital-deployed patron-data) compensation) })
            )
            false
        )

        (ok true)
    )
)

;; Submit performance assessment
(define-public (submit-assessment
        (engagement-id uint)
        (rating uint)
        (commentary (string-ascii 500))
    )
    (let (
            (assessor tx-sender)
            (engagement-data (unwrap! (map-get? engagement-ledger engagement-id)
                ERR_ENTITY_MISSING
            ))
        )
        (asserts! (is-eq (get execution-state engagement-data) "delivered")
            ERR_STATE_VIOLATION
        )
        (asserts! (and (>= rating u1) (<= rating u5)) ERR_INVALID_PARAMETERS)
        (asserts!
            (or
                (is-eq assessor (get patron engagement-data))
                (is-eq assessor (get talent engagement-data))
            )
            ERR_ACCESS_DENIED
        )

        (let ((existing-assessment (map-get? performance-assessments engagement-id)))
            (if (is-some existing-assessment)
                ;; Update existing assessment
                (let ((assessment-data (unwrap-panic existing-assessment)))
                    (if (is-eq assessor (get patron engagement-data))
                        ;; Patron assessment
                        (ok (map-set performance-assessments engagement-id
                            (merge assessment-data {
                                patron-evaluation: rating,
                                patron-commentary: commentary,
                            })
                        ))
                        ;; Talent assessment
                        (ok (map-set performance-assessments engagement-id
                            (merge assessment-data {
                                talent-evaluation: rating,
                                talent-commentary: commentary,
                            })
                        ))
                    )
                )
                ;; Create new assessment
                (if (is-eq assessor (get patron engagement-data))
                    ;; Patron assessment
                    (ok (map-set performance-assessments engagement-id {
                        patron-evaluation: rating,
                        talent-evaluation: u0,
                        patron-commentary: commentary,
                        talent-commentary: "",
                        assessed-at: block-height,
                    }))
                    ;; Talent assessment
                    (ok (map-set performance-assessments engagement-id {
                        patron-evaluation: u0,
                        talent-evaluation: rating,
                        patron-commentary: "",
                        talent-commentary: commentary,
                        assessed-at: block-height,
                    }))
                )
            )
        )
    )
)

;; Initiate arbitration proceedings
(define-public (initiate-arbitration
        (engagement-id uint)
        (grievance-statement (string-ascii 500))
    )
    (let (
            (petitioner tx-sender)
            (engagement-data (unwrap! (map-get? engagement-ledger engagement-id)
                ERR_ENTITY_MISSING
            ))
            (proceeding-id (var-get next-proceeding-id))
        )
        (asserts!
            (or
                (is-eq petitioner (get patron engagement-data))
                (is-eq petitioner (get talent engagement-data))
            )
            ERR_ACCESS_DENIED
        )
        (asserts! (is-eq (get execution-state engagement-data) "executing")
            ERR_STATE_VIOLATION
        )

        ;; Update engagement status
        (map-set engagement-ledger engagement-id
            (merge engagement-data {
                execution-state: "contested",
                contested-at: (some block-height),
            })
        )

        ;; Create arbitration proceeding
        (map-set arbitration-proceedings proceeding-id {
            engagement-reference: engagement-id,
            petitioner: petitioner,
            grievance-statement: grievance-statement,
            proceeding-state: "initiated",
            commenced-at: block-height,
            verdict-deadline: (+ block-height (var-get arbitration-window)),
            arbitrator-panel: (list),
            patron-advocates: u0,
            talent-advocates: u0,
            verdict-beneficiary: none,
        })

        (var-set next-proceeding-id (+ proceeding-id u1))
        (ok proceeding-id)
    )
)

;; Join arbitration panel (requires bond)
(define-public (join-arbitration-panel (proceeding-id uint))
    (let (
            (arbitrator tx-sender)
            (proceeding-data (unwrap! (map-get? arbitration-proceedings proceeding-id)
                ERR_ENTITY_MISSING
            ))
            (minimum-bond (var-get minimum-arbitrator-bond))
        )
        (asserts! (is-eq (get proceeding-state proceeding-data) "initiated")
            ERR_STATE_VIOLATION
        )
        (asserts! (< (len (get arbitrator-panel proceeding-data)) u5)
            ERR_STATE_VIOLATION
        )

        ;; Bond STX
        (try! (stx-transfer? minimum-bond arbitrator (as-contract tx-sender)))

        ;; Add to arbitration panel
        (map-set arbitration-proceedings proceeding-id
            (merge proceeding-data {
                arbitrator-panel: (unwrap!
                    (as-max-len?
                        (append (get arbitrator-panel proceeding-data) arbitrator)
                        u5
                    )
                    ERR_STATE_VIOLATION
                ),
                proceeding-state: (if (is-eq (+ (len (get arbitrator-panel proceeding-data)) u1) u5)
                    "deliberating"
                    "initiated"
                ),
            })
        )

        ;; Record bond
        (map-set arbitrator-commitments {
            proceeding-id: proceeding-id,
            arbitrator: arbitrator,
        } {
            bond-amount: minimum-bond,
            verdict: none,
        })

        (ok true)
    )
)

;; Cast arbitration verdict
(define-public (cast-verdict
        (proceeding-id uint)
        (favor-patron bool)
    )
    (let (
            (arbitrator tx-sender)
            (proceeding-data (unwrap! (map-get? arbitration-proceedings proceeding-id)
                ERR_ENTITY_MISSING
            ))
            (commitment-data (unwrap!
                (map-get? arbitrator-commitments {
                    proceeding-id: proceeding-id,
                    arbitrator: arbitrator,
                })
                ERR_ACCESS_DENIED
            ))
        )
        (asserts! (is-eq (get proceeding-state proceeding-data) "deliberating")
            ERR_STATE_VIOLATION
        )
        (asserts! (< block-height (get verdict-deadline proceeding-data))
            ERR_ARBITRATION_EXPIRED
        )
        (asserts! (is-none (get verdict commitment-data)) ERR_DUPLICATE_ENTRY)

        ;; Record verdict
        (map-set arbitrator-commitments {
            proceeding-id: proceeding-id,
            arbitrator: arbitrator,
        }
            (merge commitment-data { verdict: (some favor-patron) })
        )

        ;; Update verdict counts
        (if favor-patron
            (map-set arbitration-proceedings proceeding-id
                (merge proceeding-data { patron-advocates: (+ (get patron-advocates proceeding-data) u1) })
            )
            (map-set arbitration-proceedings proceeding-id
                (merge proceeding-data { talent-advocates: (+ (get talent-advocates proceeding-data) u1) })
            )
        )

        (ok true)
    )
)

;; Query Functions

(define-read-only (get-talent-profile (talent principal))
    (map-get? talent-registry talent)
)

(define-read-only (get-patron-profile (patron principal))
    (map-get? patron-registry patron)
)

(define-read-only (get-engagement-details (engagement-id uint))
    (map-get? engagement-ledger engagement-id)
)

(define-read-only (get-performance-assessment (engagement-id uint))
    (map-get? performance-assessments engagement-id)
)

(define-read-only (get-arbitration-proceeding (proceeding-id uint))
    (map-get? arbitration-proceedings proceeding-id)
)

(define-read-only (get-next-engagement-id)
    (var-get next-engagement-id)
)

(define-read-only (get-next-proceeding-id)
    (var-get next-proceeding-id)
)
