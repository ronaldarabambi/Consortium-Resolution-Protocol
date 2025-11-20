;; Consortium Resolution Protocol Smart Contract

(define-map resolution-registry 
    { resolution-index: uint }
    {
        proposition: (string-utf8 100),
        elaboration: (string-utf8 500),
        proposer: principal,
        genesis-block: uint,
        ballot-opens: uint,
        ballot-closes: uint,
        affirmative-tally: uint,
        negative-tally: uint,
        status: (string-utf8 20),
        concluded: bool
    }
)

;; Track stakeholder engagement to prevent duplicate balloting
(define-map stakeholder-engagement
    { resolution-index: uint, stakeholder: principal }
    { engaged: bool }
)

;; Tracks the next available resolution index
(define-data-var next-resolution-index uint u0)

;; Error constants
(define-constant ERR-UNAUTHORIZED (err u1))
(define-constant ERR-RESOLUTION-NOT-FOUND (err u2))
(define-constant ERR-BALLOT-NOT-ACTIVE (err u3))
(define-constant ERR-ALREADY-ENGAGED (err u4))
(define-constant ERR-BALLOT-CONCLUDED (err u5))
(define-constant ERR-RESOLUTION-ALREADY-CONCLUDED (err u6))
(define-constant ERR-INVALID-BALLOT-PERIOD (err u7))
(define-constant ERR-INVALID-PROPOSITION (err u8))
(define-constant ERR-INVALID-ELABORATION (err u9))
(define-constant ERR-INVALID-RESOLUTION-INDEX (err u10))

;; Only protocol overseer can perform admin actions
(define-constant PROTOCOL-OVERSEER tx-sender)

;; Helper function to validate string input
(define-private (validate-text-input (input (string-utf8 500)))
    (and 
        (not (is-eq input u""))
        (< (len input) u500)
    )
)

;; Helper function to validate resolution index
(define-private (validate-resolution-index (idx uint))
    (< idx (var-get next-resolution-index))
)

;; Create a new consortium resolution
(define-public (initiate-resolution 
    (proposition (string-utf8 100))
    (elaboration (string-utf8 500))
    (ballot-opens uint)
    (ballot-closes uint)
)
    (begin
        ;; Validate inputs
        (asserts! (validate-text-input proposition) ERR-INVALID-PROPOSITION)
        (asserts! (validate-text-input elaboration) ERR-INVALID-ELABORATION)
        
        ;; Validate ballot period
        (asserts! (> ballot-closes ballot-opens) ERR-INVALID-BALLOT-PERIOD)
        
        ;; Get next resolution index
        (let ((resolution-index (var-get next-resolution-index)))
            
            ;; Store resolution details
            (map-set resolution-registry 
                { resolution-index: resolution-index }
                {
                    proposition: proposition,
                    elaboration: elaboration,
                    proposer: tx-sender,
                    genesis-block: block-height,
                    ballot-opens: ballot-opens,
                    ballot-closes: ballot-closes,
                    affirmative-tally: u0,
                    negative-tally: u0,
                    status: u"PENDING",
                    concluded: false
                }
            )
            
            ;; Increment resolution index
            (var-set next-resolution-index (+ resolution-index u1))
            
            ;; Return resolution index
            (ok resolution-index)
        )
    )
)

;; Submit ballot on a consortium resolution
(define-public (submit-ballot 
    (resolution-index uint)
    (affirmative bool)
)
    (begin
        ;; Validate resolution index
        (asserts! (validate-resolution-index resolution-index) ERR-INVALID-RESOLUTION-INDEX)
        
        (let 
            (
                (resolution (unwrap! 
                    (map-get? resolution-registry { resolution-index: resolution-index }) 
                    ERR-RESOLUTION-NOT-FOUND
                ))
                (current-block block-height)
            )
            ;; Check ballot is active
            (asserts! 
                (and 
                    (<= current-block (get ballot-closes resolution))
                    (>= current-block (get ballot-opens resolution))
                ) 
                ERR-BALLOT-NOT-ACTIVE
            )
            
            ;; Prevent duplicate balloting
            (asserts! 
                (is-none (map-get? stakeholder-engagement 
                    { resolution-index: resolution-index, stakeholder: tx-sender }
                )) 
                ERR-ALREADY-ENGAGED
            )
            
            ;; Record stakeholder engagement
            (map-set stakeholder-engagement 
                { resolution-index: resolution-index, stakeholder: tx-sender }
                { engaged: true }
            )
            
            ;; Update ballot tallies
            (if affirmative
                (map-set resolution-registry 
                    { resolution-index: resolution-index }
                    (merge resolution { 
                        affirmative-tally: (+ (get affirmative-tally resolution) u1) 
                    })
                )
                (map-set resolution-registry 
                    { resolution-index: resolution-index }
                    (merge resolution { 
                        negative-tally: (+ (get negative-tally resolution) u1) 
                    })
                )
            )
            
            (ok true)
        )
    )
)

;; Conclude a consortium resolution if balloting has ended and it passes
(define-public (conclude-resolution (resolution-index uint))
    (begin
        ;; Validate resolution index
        (asserts! (validate-resolution-index resolution-index) ERR-INVALID-RESOLUTION-INDEX)
        
        (let 
            (
                (resolution (unwrap! 
                    (map-get? resolution-registry { resolution-index: resolution-index }) 
                    ERR-RESOLUTION-NOT-FOUND
                ))
                (current-block block-height)
            )
            ;; Check resolution hasn't been concluded
            (asserts! (not (get concluded resolution)) ERR-RESOLUTION-ALREADY-CONCLUDED)
            
            ;; Check balloting has ended
            (asserts! (> current-block (get ballot-closes resolution)) ERR-BALLOT-NOT-ACTIVE)
            
            ;; Check if resolution passes (more affirmative ballots than negative)
            (let ((ratified (> (get affirmative-tally resolution) (get negative-tally resolution))))
                (if ratified
                    (begin
                        ;; Mark resolution as ratified
                        (map-set resolution-registry 
                            { resolution-index: resolution-index }
                            (merge resolution { 
                                status: u"RATIFIED",
                                concluded: true 
                            })
                        )
                        (ok true)
                    )
                    (begin
                        ;; Mark resolution as declined
                        (map-set resolution-registry 
                            { resolution-index: resolution-index }
                            (merge resolution { 
                                status: u"DECLINED",
                                concluded: true 
                            })
                        )
                        (ok false)
                    )
                )
            )
        )
    )
)

;; Read a consortium resolution's details
(define-read-only (retrieve-resolution-details (resolution-index uint))
    (if (validate-resolution-index resolution-index)
        (map-get? resolution-registry { resolution-index: resolution-index })
        none
    )
)

;; Administrative function to nullify a resolution (only by protocol overseer)
(define-public (nullify-resolution (resolution-index uint))
    (begin
        ;; Validate resolution index
        (asserts! (validate-resolution-index resolution-index) ERR-INVALID-RESOLUTION-INDEX)
        
        (let 
            (
                (resolution (unwrap! 
                    (map-get? resolution-registry { resolution-index: resolution-index }) 
                    ERR-RESOLUTION-NOT-FOUND
                ))
            )
            ;; Only protocol overseer can nullify
            (asserts! (is-eq tx-sender PROTOCOL-OVERSEER) ERR-UNAUTHORIZED)
            
            ;; Update resolution status
            (map-set resolution-registry 
                { resolution-index: resolution-index }
                (merge resolution { 
                    status: u"NULLIFIED",
                    concluded: true 
                })
            )
            
            (ok true)
        )
    )
)

;; Get total number of consortium resolutions
(define-read-only (retrieve-total-resolutions)
    (var-get next-resolution-index)
)