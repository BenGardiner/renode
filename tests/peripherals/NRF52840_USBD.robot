# Register-level tests for the nRF52840 USBD peripheral (USB.NRF_USBD).
#
# Every expectation below is grounded in the nRF52840 Product
# Specification (USBD chapter: register table and bit fields) and the
# Nordic CMSIS-SVD for the nRF52840, with one exception, stated at
# its case: the INTEN case's mask value was observed from a real
# driver's USBD-start programming and is decoded there per the SVD
# bit positions. Two conclusions shape the cases:
#   - AMOUNT (in EPIN[n]/EPOUT[n]) is read-only in the SVD; the model
#     sets it when a transfer completes. The EasyDMA case therefore
#     drives a transfer and then reads AMOUNT, and asserts that a bus
#     write to AMOUNT is ignored.
#   - The SETUP registers and USBADDR are read-only views in the
#     SVD, so no EP0 behaviour is reachable by register writes
#     alone; EP0 is covered through the setup pipe instead (next
#     paragraph).
#
# EP0 coverage (fix-plan TST-15): the driver's setup helpers
# (NRF52840_USBD.py: usbd_host_setup_write / usbd_host_setup_only)
# deliver a real SETUP packet through the core's own
# USBPipeSetupEp0 into the model's setup handler - the same entry
# a USBConnector-attached host's control transfers traverse.
# Covered in-suite on that route: a SETUP landing (the SETUP
# registers, EVENTS_EP0SETUP), an EP0 OUT data stage (buffering,
# SIZE.EPOUT[0], delivery to RAM), that data stage's ENABLE /
# halt gating (fix-plan MOD-2b), SET_ADDRESS landing in
# USBADDR, and multi-packet EP0 IN data stages delivered whole
# (fix-plan LB-2: short-packet and zero-length-packet stage
# endings, via the driver's setup-read helpers). Covered only by the enumeration route
# (tests/platforms/NRF52840_USBD_Enumeration.robot and the local
# firmware-in-the-loop gate): the full host-stack sequence -
# descriptor data stages driven by a real host in both
# directions, address assignment and SET_CONFIGURATION as part of
# an enumeration - because this suite has no host stack, only the
# pipe. The pipe layer itself performs no address or
# configuration filtering (fix-plan ADJ-12), so address /
# stage-order blindness is structural in every monitor-driven
# route. The stalled-EP0 callback retirement (fix-plan MOD-5) is
# observable only in the model's log - a displaced-callback
# warning that no longer fires - not in any register, and is not
# asserted here. (This statement replaces an earlier header claim
# that SET_ADDRESS "cannot be exercised from the monitor": that
# was true of register writes and of the write/read pipes, and
# was disproven for the setup pipe by experiment in the fix
# round's Phase 2, 2026-12-06.)
#
# Structure imitates tests/peripherals/NRF52840_GPIO.robot: no Settings
# section, register access through
# `Execute Command <periph> ReadDoubleWord/WriteDoubleWord <hex>`.
# One deliberate deviation (fix-plan TST-6): a *** Keywords ***
# section templates the two eightfold endpoint-triple stanzas
# (the IN drive case and the OUT arm case); upstream's own files
# are keyword-free (fix-plan ADJ-10), so the deviation is a local
# readability choice for those two stanzas only, not an idiom
# correction.
#
# Case inventory (fix-plan TST-14): the case count mixes two
# kinds. Behavioural cases drive transfers, gating, toggles or
# the host paths and assert consequences - every case not named
# in the next sentence. Storage-semantics cases pin only that
# registers store, mask or read back as the SVD defines, with no
# transfer: Should Read Task Registers As Zero, Should Store
# USBPULLUP And Endpoint Enables, Should Store Only The Defined
# SHORTS Bits, and the store/clear first half of Should Store
# And Clear Event Registers. Should Not Fault Reading SETUP
# Registers On A Fresh Machine is neither kind: it is a
# no-crash guard (see its own comment).
#
# Sub-word accesses (fix-plan TST-16): the SVD defines every
# USBD register as 32-bit and the model is a double-word
# peripheral, so byte/halfword accesses never reach it - the
# bus layer synthesises them from double-word accesses (a byte
# read extracts from a double-word read; a byte write is a
# read-modify-write of the containing word). That is inherited
# Renode platform semantics, identical for every double-word
# peripheral, and no case pins it here.
#
# FRAMECNTR (0x520) is deliberately NOT asserted anywhere in this
# file: it is read-only on silicon (a SOF frame counter), while the
# model holds it as plain storage because no start-of-frame reaches
# it. A storage assertion here would pin the shell behaviour as if
# it were correct (work-plan P6-5).

*** Keywords ***
Drive IN Endpoint Triple And Assert Amount
    [Arguments]  ${ptr_addr}  ${maxcnt_addr}  ${amount_addr}  ${task_addr}  ${ptr}  ${count}
    Execute Command             usbd WriteDoubleWord ${ptr_addr} ${ptr}
    Execute Command             usbd WriteDoubleWord ${maxcnt_addr} ${count}
    ${x}=  Execute Command      usbd ReadDoubleWord ${ptr_addr}
    Should Be Equal As Numbers  ${x}   ${ptr}
    ${x}=  Execute Command      usbd ReadDoubleWord ${maxcnt_addr}
    Should Be Equal As Numbers  ${x}   ${count}
    Execute Command             usbd WriteDoubleWord ${amount_addr} ${count}
    ${x}=  Execute Command      usbd ReadDoubleWord ${amount_addr}
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord ${task_addr} 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord ${amount_addr}
    Should Be Equal As Numbers  ${x}   ${count}

Arm OUT Endpoint Triple And Assert Nothing Completes
    [Arguments]  ${ptr_addr}  ${maxcnt_addr}  ${amount_addr}  ${task_addr}  ${ptr}  ${count}
    Execute Command             usbd WriteDoubleWord ${ptr_addr} ${ptr}
    Execute Command             usbd WriteDoubleWord ${maxcnt_addr} ${count}
    ${x}=  Execute Command      usbd ReadDoubleWord ${ptr_addr}
    Should Be Equal As Numbers  ${x}   ${ptr}
    ${x}=  Execute Command      usbd ReadDoubleWord ${maxcnt_addr}
    Should Be Equal As Numbers  ${x}   ${count}
    Execute Command             usbd WriteDoubleWord ${amount_addr} ${count}
    ${x}=  Execute Command      usbd ReadDoubleWord ${amount_addr}
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord ${task_addr} 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord ${amount_addr}
    Should Be Equal As Numbers  ${x}   0x0

*** Test Cases ***
Should Respect INTEN INTENSET INTENCLR Semantics
    # this is necessary to handle buttons on a paused simulation
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # INTEN reads back 0 after reset
    ${x}=  Execute Command      usbd ReadDoubleWord 0x300
    Should Be Equal As Numbers  ${x}   0x0

    # INTEN write replaces the mask (product specification: INTEN at
    # 0x300, INTENSET at 0x304, INTENCLR at 0x308). The value written
    # here is the interrupt mask a real driver was observed to program
    # at USBD start; decoded per the SVD bit positions (USBRESET 0,
    # STARTED 1, ENDEPIN0 2, EP0DATADONE 10, ENDEPOUT0 12, USBEVENT
    # 22, EP0SETUP 23, EPDATA 24) it is USBRESET | STARTED | ENDEPIN0
    # | EP0DATADONE | ENDEPOUT0 | USBEVENT | EP0SETUP | EPDATA. Any
    # value would serve: the replace / OR / clear semantics are what
    # is asserted, not the pattern itself. (Decode corrected
    # 2026-12-04 against the SVD / nrf52840_bitfields.h; an earlier
    # comment named the bits after a different peripheral's layout.)
    Execute Command             usbd WriteDoubleWord 0x300 0x1c01407
    ${x}=  Execute Command      usbd ReadDoubleWord 0x300
    Should Be Equal As Numbers  ${x}   0x1c01407

    # INTENSET ORs bits in: set bit 11 (ENDISOIN, per the SVD)
    Execute Command             usbd WriteDoubleWord 0x304 0x800
    ${x}=  Execute Command      usbd ReadDoubleWord 0x300
    Should Be Equal As Numbers  ${x}   0x1c01c07

    # INTENSET itself reads back the current mask
    ${x}=  Execute Command      usbd ReadDoubleWord 0x304
    Should Be Equal As Numbers  ${x}   0x1c01c07

    # INTENCLR clears bits: clear bit 11 again
    Execute Command             usbd WriteDoubleWord 0x308 0x800
    ${x}=  Execute Command      usbd ReadDoubleWord 0x300
    Should Be Equal As Numbers  ${x}   0x1c01407

    # INTENCLR itself reads back the current mask
    ${x}=  Execute Command      usbd ReadDoubleWord 0x308
    Should Be Equal As Numbers  ${x}   0x1c01407

    # INTENCLR of a bit that is set, then INTEN write replaces wholesale
    Execute Command             usbd WriteDoubleWord 0x308 0x7
    ${x}=  Execute Command      usbd ReadDoubleWord 0x300
    Should Be Equal As Numbers  ${x}   0x1c01400
    Execute Command             usbd WriteDoubleWord 0x300 0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x300
    Should Be Equal As Numbers  ${x}   0x0

Should Set EVENTCAUSE READY On ENABLE
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # EVENTCAUSE reads back 0 before ENABLE (product specification:
    # EVENTCAUSE.READY is set when the peripheral is enabled)
    ${x}=  Execute Command      usbd ReadDoubleWord 0x400
    Should Be Equal As Numbers  ${x}   0x0

    # ENABLE with bit 0 set sets EVENTCAUSE READY (bit 11)
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x400
    Should Be Equal As Numbers  ${x}   0x800

    # ENABLE itself stores the written value
    ${x}=  Execute Command      usbd ReadDoubleWord 0x500
    Should Be Equal As Numbers  ${x}   0x1

    # READY is never cleared by the model: a second ENABLE write keeps it
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x400
    Should Be Equal As Numbers  ${x}   0x800

    # The hardware setting READY also raised EVENTS_USBEVENT
    # (0x158): any hardware change to EVENTCAUSE generates the
    # USBEVENT event.
    ${x}=  Execute Command      usbd ReadDoubleWord 0x158
    Should Be Equal As Numbers  ${x}   0x1
    Execute Command             usbd WriteDoubleWord 0x158 0x0

    # EVENTCAUSE clears by writing 1 (write-1-to-clear): writing
    # back the just-read value clears READY, and a firmware write
    # can never set it - writing 0x800 to the now-clear register
    # leaves it clear.
    Execute Command             usbd WriteDoubleWord 0x400 0x800
    ${x}=  Execute Command      usbd ReadDoubleWord 0x400
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x400 0x800
    ${x}=  Execute Command      usbd ReadDoubleWord 0x400
    Should Be Equal As Numbers  ${x}   0x0

Should Drive IN Transfers On Every Endpoint
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # Every EPIN endpoint's EasyDMA triple (product specification:
    # EPIN[n] at 0x600 + 0x14*n, TASKS_STARTEPIN[n] at 0x004 + 4*n),
    # driven end to end: PTR/MAXCNT store, a bus write to the
    # read-only AMOUNT is ignored, and STARTEPIN[n] completes a
    # transfer of MAXCNT bytes out of RAM at PTR (bare platform RAM
    # reads as zeros; the byte contents of an IN transfer are
    # asserted by the IN data-integrity case, the count is what is
    # pinned here). The silicon sequence is performed first
    # (fix-plan TST-12): ENABLE the peripheral (EVENTCAUSE.READY
    # answers), then EPINEN. A transfer on a peripheral that was
    # never enabled completes nothing (fix-plan MOD-2) - which
    # is what this case pinned by accident before the re-basing.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x400
    Should Be Equal As Numbers  ${x}   0x800
    Execute Command             usbd WriteDoubleWord 0x510 0xFF

    # EPIN0..EPIN7 triples (PTR / MAXCNT / AMOUNT / STARTEPIN
    # addresses per endpoint, from the register map above),
    # templated by the Keywords section (fix-plan TST-6).
    Drive IN Endpoint Triple And Assert Amount  0x600  0x604  0x608  0x004  0x20001000  0x04
    Drive IN Endpoint Triple And Assert Amount  0x614  0x618  0x61C  0x008  0x20001800  0x08
    Drive IN Endpoint Triple And Assert Amount  0x628  0x62C  0x630  0x00C  0x20002000  0x0C
    Drive IN Endpoint Triple And Assert Amount  0x63C  0x640  0x644  0x010  0x20002800  0x10
    Drive IN Endpoint Triple And Assert Amount  0x650  0x654  0x658  0x014  0x20003000  0x14
    Drive IN Endpoint Triple And Assert Amount  0x664  0x668  0x66C  0x018  0x20003800  0x18
    Drive IN Endpoint Triple And Assert Amount  0x678  0x67C  0x680  0x01C  0x20004000  0x1C
    Drive IN Endpoint Triple And Assert Amount  0x68C  0x690  0x694  0x020  0x20004800  0x20

    # Aggregate bookkeeping: every endpoint's completion landed
    # in EPSTATUS (bits 0-7), and in EPDATASTATUS for the
    # endpoints that have a data-status bit (bits 1-7; EP0 has
    # none, per the SVD).
    ${x}=  Execute Command      usbd ReadDoubleWord 0x468
    Should Be Equal As Numbers  ${x}   0xFF
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0xFE

Should Store EPOUT Triples And Arm Every Endpoint
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # Every EPOUT endpoint's EasyDMA triple (product specification:
    # EPOUT[n] at 0x700 + 0x14*n, TASKS_STARTEPOUT[n] at
    # 0x028 + 4*n): PTR/MAXCNT store, a bus write to the read-only
    # AMOUNT is ignored, and arming the endpoint with nothing
    # buffered completes nothing - AMOUNT reads 0. Delivered
    # content is deliberately not claimed here: an OUT transfer's
    # delivered count, RAM contents and SIZE.EPOUT on every bulk
    # endpoint are asserted by the SIZE/status case below, and in
    # full for EPOUT1 by the host-OUT case. EPOUTEN gates the data
    # path, so all endpoints are enabled first.
    Execute Command             usbd WriteDoubleWord 0x514 0xFF

    # EPOUT0..EPOUT7 triples (PTR / MAXCNT / AMOUNT /
    # STARTEPOUT addresses per endpoint), templated by the
    # Keywords section (fix-plan TST-6).
    Arm OUT Endpoint Triple And Assert Nothing Completes  0x700  0x704  0x708  0x028  0x20011000  0x08
    Arm OUT Endpoint Triple And Assert Nothing Completes  0x714  0x718  0x71C  0x02C  0x20011800  0x10
    Arm OUT Endpoint Triple And Assert Nothing Completes  0x728  0x72C  0x730  0x030  0x20012000  0x18
    Arm OUT Endpoint Triple And Assert Nothing Completes  0x73C  0x740  0x744  0x034  0x20012800  0x20
    Arm OUT Endpoint Triple And Assert Nothing Completes  0x750  0x754  0x758  0x038  0x20013000  0x28
    Arm OUT Endpoint Triple And Assert Nothing Completes  0x764  0x768  0x76C  0x03C  0x20013800  0x30
    Arm OUT Endpoint Triple And Assert Nothing Completes  0x778  0x77C  0x780  0x040  0x20014000  0x38
    Arm OUT Endpoint Triple And Assert Nothing Completes  0x78C  0x790  0x794  0x044  0x20014800  0x40

    # Nothing was delivered anywhere: no endpoint's status or
    # data-status bit is set.
    ${x}=  Execute Command      usbd ReadDoubleWord 0x468
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x0

Should Store And Clear Event Registers
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # event registers store whatever was last written: host writes 1,
    # firmware clears by writing 0 (the EVENTS_* convention in the
    # product specification). No auto-clear on read and no auto-set
    # except where the model itself raises an event (SETUP handling,
    # ENABLE).
    Execute Command             usbd WriteDoubleWord 0x100 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x100
    Should Be Equal As Numbers  ${x}   0x1
    Execute Command             usbd WriteDoubleWord 0x100 0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x100
    Should Be Equal As Numbers  ${x}   0x0

    # EVENTS_ENDEPIN0 (0x108)
    Execute Command             usbd WriteDoubleWord 0x108 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x108
    Should Be Equal As Numbers  ${x}   0x1
    Execute Command             usbd WriteDoubleWord 0x108 0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x108
    Should Be Equal As Numbers  ${x}   0x0

    # EVENTS_EP0DATADONE (0x128)
    Execute Command             usbd WriteDoubleWord 0x128 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x128
    Should Be Equal As Numbers  ${x}   0x1
    Execute Command             usbd WriteDoubleWord 0x128 0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x128
    Should Be Equal As Numbers  ${x}   0x0

    # EVENTS_ENDEPOUT0 (0x130)
    Execute Command             usbd WriteDoubleWord 0x130 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x130
    Should Be Equal As Numbers  ${x}   0x1
    Execute Command             usbd WriteDoubleWord 0x130 0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x130
    Should Be Equal As Numbers  ${x}   0x0

    # EVENTS_EP0SETUP (0x15C) stores the written value like any event
    Execute Command             usbd WriteDoubleWord 0x15C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x15C
    Should Be Equal As Numbers  ${x}   0x1
    Execute Command             usbd WriteDoubleWord 0x15C 0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x15C
    Should Be Equal As Numbers  ${x}   0x0

    # EVENTS_EPDATA (0x160)
    Execute Command             usbd WriteDoubleWord 0x160 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x160
    Should Be Equal As Numbers  ${x}   0x1
    Execute Command             usbd WriteDoubleWord 0x160 0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x160
    Should Be Equal As Numbers  ${x}   0x0

    # EPDATASTATUS (0x46C) and EPSTATUS (0x468) are set by the
    # hardware as transfers complete and cleared by the firmware
    # writing 1 to the bit (write-1-to-clear in the product
    # specification) - they are not plain storage, and the clear
    # idiom (register = mask) must never set a bit. Drive an EPIN1
    # transfer: the model sets EPDATASTATUS bit 1 and EPSTATUS
    # bit 1 on completion. (The transfer performs the silicon
    # sequence - ENABLE, then EPINEN; fix-plan TST-12.)
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x510 0x2
    Execute Command             usbd WriteDoubleWord 0x614 0x20002000
    Execute Command             usbd WriteDoubleWord 0x618 0x08
    Execute Command             usbd WriteDoubleWord 0x008 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x2
    ${x}=  Execute Command      usbd ReadDoubleWord 0x468
    Should Be Equal As Numbers  ${x}   0x2
    # A write of 0 has no effect on a set bit
    Execute Command             usbd WriteDoubleWord 0x46C 0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x2
    # A write of 1 clears the bit
    Execute Command             usbd WriteDoubleWord 0x46C 0x2
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x468 0x2
    ${x}=  Execute Command      usbd ReadDoubleWord 0x468
    Should Be Equal As Numbers  ${x}   0x0
    # Writing 1 to a bit that is not set does not set it (EPOUT1
    # in EPSTATUS is bit 17)
    Execute Command             usbd WriteDoubleWord 0x468 0x20000
    ${x}=  Execute Command      usbd ReadDoubleWord 0x468
    Should Be Equal As Numbers  ${x}   0x0

Should Read Task Registers As Zero
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # task registers hold no readable state (the SVD lists TASKS_*
    # as write-only triggers) and read as 0, even after being written
    ${x}=  Execute Command      usbd ReadDoubleWord 0x004
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x004 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x004
    Should Be Equal As Numbers  ${x}   0x0

    ${x}=  Execute Command      usbd ReadDoubleWord 0x050
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x050 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x050
    Should Be Equal As Numbers  ${x}   0x0

Should Store USBPULLUP And Endpoint Enables
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # USBPULLUP write 1 connects the pull-up (USBPULLUP at 0x504 in
    # the product specification)
    Execute Command             usbd WriteDoubleWord 0x504 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x504
    Should Be Equal As Numbers  ${x}   0x1

    # EPINEN / EPOUTEN are plain storage the firmware writes during
    # enumeration; the post-enumeration values are asserted by the
    # local firmware-in-the-loop gate, these are the storage
    # semantics (EPINEN at 0x510, EPOUTEN at 0x514 in the product
    # specification)
    Execute Command             usbd WriteDoubleWord 0x510 0x7
    Execute Command             usbd WriteDoubleWord 0x514 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x510
    Should Be Equal As Numbers  ${x}   0x7
    ${x}=  Execute Command      usbd ReadDoubleWord 0x514
    Should Be Equal As Numbers  ${x}   0x1

Should Restore Datasheet State On Reset
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # Dirty the model first: an INTEN mask, EVENTCAUSE READY via
    # ENABLE, and an EPIN1 transfer (which sets EPDATASTATUS bit 1,
    # EPSTATUS bit 1 and EPIN1 AMOUNT). EPSTATUS / EPDATASTATUS are
    # backed by state outside the register collection, so a Reset()
    # that only resets the registers leaves them standing.
    Execute Command             usbd WriteDoubleWord 0x300 0x1c01407
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x400
    Should Be Equal As Numbers  ${x}   0x800
    Execute Command             usbd WriteDoubleWord 0x510 0x2
    Execute Command             usbd WriteDoubleWord 0x614 0x20002000
    Execute Command             usbd WriteDoubleWord 0x618 0x08
    Execute Command             usbd WriteDoubleWord 0x008 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x2
    ${x}=  Execute Command      usbd ReadDoubleWord 0x468
    Should Be Equal As Numbers  ${x}   0x2

    Execute Command             usbd Reset

    # After reset everything reads its datasheet reset value:
    # INTEN 0, EVENTCAUSE 0 (READY clear), EPDATASTATUS 0,
    # EPSTATUS 0, USBADDR 0, EPIN1 AMOUNT 0, EPINEN/EPOUTEN at
    # their SVD reset value 0x1 (EP0 only - asserted since
    # fix-plan TST-10; before fix-plan MOD-4 the model's Reset()
    # read 0 for both, contradicting the SVD and the model's own
    # bus-reset path, and this case asserted neither), and the
    # SETUP registers read the all-zero packet.
    ${x}=  Execute Command      usbd ReadDoubleWord 0x300
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x510
    Should Be Equal As Numbers  ${x}   0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x514
    Should Be Equal As Numbers  ${x}   0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x400
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x468
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x470
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x61C
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x480
    Should Be Equal As Numbers  ${x}   0x0

Should Not Complete Transfers On Disabled Endpoints
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # EPINEN/EPOUTEN gate the data path (product specification: a
    # transfer on a disabled endpoint is NAKed and never completes).
    # EPIN1 is not enabled here: STARTEPIN1 must complete nothing -
    # AMOUNT stays 0 and no EPDATASTATUS bit is set.
    Execute Command             usbd WriteDoubleWord 0x614 0x20002000
    Execute Command             usbd WriteDoubleWord 0x618 0x08
    Execute Command             usbd WriteDoubleWord 0x008 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x61C
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x0

    # Enable the peripheral (ENABLE at 0x500) and EPIN1 (EPINEN
    # at 0x510), and drive the same transfer: now it completes -
    # AMOUNT reads the transferred count and EPDATASTATUS bit 1
    # is set by the model. (Fix-plan TST-12: the completion half
    # performs the full silicon sequence; the disabled half above
    # keeps EPINEN as the only missing gate, and the
    # peripheral-level ENABLE gate has its own case below.)
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x510 0x2
    Execute Command             usbd WriteDoubleWord 0x008 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x61C
    Should Be Equal As Numbers  ${x}   0x08
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x2

Should Not Raise Completion Events For Transfers That Never Happened
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # Arming an OUT endpoint with nothing buffered is not a
    # transfer: STARTEPOUT0 must raise neither ENDEPOUT0 (0x130)
    # nor EP0DATADONE (0x128), and AMOUNT reads 0. (A host
    # zero-length packet is a real transfer and does complete;
    # that path needs a host and is covered by the enumeration
    # runs.)
    Execute Command             usbd WriteDoubleWord 0x514 0x1
    Execute Command             usbd WriteDoubleWord 0x700 0x20003000
    Execute Command             usbd WriteDoubleWord 0x704 0x10
    Execute Command             usbd WriteDoubleWord 0x028 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x130
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x128
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x708
    Should Be Equal As Numbers  ${x}   0x0

    # EP0RCVOUT only arms the OUT data stage; with nothing pending
    # it raises no completion event either.
    Execute Command             usbd WriteDoubleWord 0x04C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x130
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x128
    Should Be Equal As Numbers  ${x}   0x0

    # A real IN transfer, by contrast, raises STARTED (0x104) at
    # its start and ENDEPIN1 (0x10C) on completion. (ENABLE
    # first, then EPINEN - the silicon sequence, fix-plan
    # TST-12; the arming legs above need neither, as nothing
    # completes there either way.)
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x510 0x2
    Execute Command             usbd WriteDoubleWord 0x614 0x20002000
    Execute Command             usbd WriteDoubleWord 0x618 0x08
    Execute Command             usbd WriteDoubleWord 0x008 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x104
    Should Be Equal As Numbers  ${x}   0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x10C
    Should Be Equal As Numbers  ${x}   0x1

Should Reflect EP0 Halt State In HALTED
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # HALTED.EPIN0 (0x420) and HALTED.EPOUT0 (0x444) report the
    # endpoint halt state (product specification, HALTED register
    # group at 0x420); both read 0 (not halted) on a fresh machine,
    # at defined offsets - not as unhandled reads.
    ${x}=  Execute Command      usbd ReadDoubleWord 0x420
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x444
    Should Be Equal As Numbers  ${x}   0x0

    # Stall EPOUT0 through the EPSTALL register (0x518: EP=0,
    # IO=0 (OUT), STALL=1 -> 0x100): HALTED.EPOUT0 reads 1.
    Execute Command             usbd WriteDoubleWord 0x518 0x100
    ${x}=  Execute Command      usbd ReadDoubleWord 0x444
    Should Be Equal As Numbers  ${x}   0x1
    # Unstall (STALL=0) clears it again.
    Execute Command             usbd WriteDoubleWord 0x518 0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x444
    Should Be Equal As Numbers  ${x}   0x0

    # TASKS_EP0STALL (0x054) stalls the control endpoint: both
    # directions report halted. TASKS_EP0STATUS (0x050) clears
    # the halt state in this model. Wording per fix-plan ADJ-9:
    # the SVD defines EP0STATUS only as "Allows status stage on
    # control endpoint 0" - no source read for the fix round
    # documents it as the stall resume, and on silicon an EP0
    # stall ends with the next SETUP token; the halt-clearing
    # here is a model behaviour, stated as such. (This case and
    # its per-endpoint sibling pin halt *state* only; transfers
    # attempted on a halted endpoint are the separate case
    # below, fix-plan TST-13. Names reworded, fix-plan TST-5.)
    Execute Command             usbd WriteDoubleWord 0x054 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x444
    Should Be Equal As Numbers  ${x}   0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x420
    Should Be Equal As Numbers  ${x}   0x1
    Execute Command             usbd WriteDoubleWord 0x050 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x444
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x420
    Should Be Equal As Numbers  ${x}   0x0

Should Treat EVENTS_USBRESET As A Plain Event Register
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # EVENTS_USBRESET (0x100) is a plain event register: a write
    # of 1 latches the event like any other, and it is cleared by
    # writing 0. It must not act as a command - an earlier version
    # of the model discarded every buffered OUT transfer on a
    # write of 1, which no bus reset ever asked it to do (a real
    # bus reset cannot be delivered to a device model by the USB
    # core at all today). The buffered transfer below is what
    # makes that cited defect detectable here (SF fix run
    # 2026-12-19, SF-6): without it, this case passed serenely
    # against a model that still discarded on the write.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x514 0x2
    Execute Command             usbd WriteDoubleWord 0x714 0x20003000
    Execute Command             usbd WriteDoubleWord 0x718 0x40
    Execute Command             include @tests/peripherals/NRF52840_USBD.py
    Execute Command             usbd_host_write 1 5 0x42EFBEADDE
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A4
    Should Be Equal As Numbers  ${x}   0x5

    Execute Command             usbd WriteDoubleWord 0x100 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x100
    Should Be Equal As Numbers  ${x}   0x1
    Execute Command             usbd WriteDoubleWord 0x100 0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x100
    Should Be Equal As Numbers  ${x}   0x0

    # The buffered transfer survived both writes intact: its
    # size still stands, and arming the endpoint delivers the
    # payload to RAM unchanged.
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A4
    Should Be Equal As Numbers  ${x}   0x5
    Execute Command             usbd WriteDoubleWord 0x02C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x71C
    Should Be Equal As Numbers  ${x}   0x5
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20003000
    Should Be Equal As Numbers  ${x}   0xEFBEADDE
    ${x}=  Execute Command      sysbus ReadByte 0x20003004
    Should Be Equal As Numbers  ${x}   0x42

Should Not Fault Reading SETUP Registers On A Fresh Machine
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # The eight SETUP registers (0x480-0x49C in the product
    # specification) are read-only views of the last setup packet.
    # Before the first setup packet arrives they must read as the
    # all-zero packet - and reading them must not fault the
    # peripheral. (Work-plan P2-5 adjudicated the fresh-machine
    # defect this once hunted impossible - the setup state is a
    # plain struct, zero-initialised - so this case is a no-crash
    # guard, not SETUP coverage; it is named as the guard it is
    # since fix-plan TST-14. Real SETUP coverage lives in the
    # setup-pipe cases - the SET_ADDRESS case and the SETUP data
    # stage cases - and in the enumeration test.)
    ${x}=  Execute Command      usbd ReadDoubleWord 0x480
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x484
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x488
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x48C
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x490
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x494
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x498
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x49C
    Should Be Equal As Numbers  ${x}   0x0

Should Honour DTOGGLE Firmware-Facing Semantics
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # DTOGGLE (0x50C in the product specification / SVD: EP bits
    # 0-2, IO bit 7, VALUE bits 8-9 = Nop/Data0/Data1) reads back
    # its reset value 0x100 on a fresh machine: EP0 OUT selected,
    # and VALUE reports the selected endpoint's live toggle -
    # DATA0 (1) before any transfer.
    #
    # Scope (fix-plan TST-5): this case pins the register's
    # firmware-facing semantics - endpoint selection and the
    # VALUE write/read of the live toggle. Its one transfer leg
    # is a single packet; per-packet advance over multi-packet
    # transfers is pinned by the multi-packet case (fix-plan
    # TST-3). The toggle's effect on the wire is asserted
    # nowhere: the core packetises transfers itself and keeps no
    # DATA0/DATA1 state (limitation list).
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x100

    # Force EP3 OUT to DATA1 (EP=3, IO=0, VALUE=2 -> 0x203): the
    # read-back shows the forced state, not just the written bits.
    Execute Command             usbd WriteDoubleWord 0x50C 0x203
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x203

    # Select EP3 IN with VALUE=Nop (0x83): a pure selection
    # changes nothing, and VALUE reports EP3 IN's own toggle -
    # still DATA0, so the register reads 0x183.
    Execute Command             usbd WriteDoubleWord 0x50C 0x83
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x183

    # A completed IN transfer on EP3 advances its toggle: after
    # STARTEPIN3 the same Nop selection reads DATA1 (0x283).
    # (ENABLE first, then EPINEN - fix-plan TST-12.)
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x510 0x8
    Execute Command             usbd WriteDoubleWord 0x650 0x20002000
    Execute Command             usbd WriteDoubleWord 0x654 0x08
    Execute Command             usbd WriteDoubleWord 0x010 0x1
    Execute Command             usbd WriteDoubleWord 0x50C 0x83
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x283

    # The driver's own stall recovery performs this same
    # DTOGGLE write: usb_dc_ep_clear_stall clears the toggle
    # with an explicit DTOGGLE write (VALUE=Data0, 0x183)
    # before unstalling, so the write below is that mechanism
    # itself - not a stand-in for a host action - and unstall
    # alone resets nothing (fix-plan ADJ-4). The register reads
    # the forced state.
    Execute Command             usbd WriteDoubleWord 0x50C 0x183
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x183

Should Apply Datasheet Consequences On Bus Reset Via Direct Invocation
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # Dirty the model into a configured, mid-session state: an
    # INTEN mask, the peripheral enabled, several endpoints
    # enabled, an EPIN1 transfer (EPDATASTATUS/EPSTATUS set,
    # AMOUNT standing), a stall on EPOUT0, and a forced DATA1
    # toggle on EP2 OUT. (The ENABLE write is part of the
    # dirtying since fix-plan TST-12: without it the EPIN1
    # transfer no longer lands, fix-plan MOD-2.)
    Execute Command             usbd WriteDoubleWord 0x300 0x1c01407
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x510 0x1F
    Execute Command             usbd WriteDoubleWord 0x514 0x3
    Execute Command             usbd WriteDoubleWord 0x614 0x20002000
    Execute Command             usbd WriteDoubleWord 0x618 0x08
    Execute Command             usbd WriteDoubleWord 0x008 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x2
    Execute Command             usbd WriteDoubleWord 0x518 0x100
    ${x}=  Execute Command      usbd ReadDoubleWord 0x444
    Should Be Equal As Numbers  ${x}   0x1
    Execute Command             usbd WriteDoubleWord 0x50C 0x202
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x202

    # The model's bus-reset entry point (OnBusReset): the USB core
    # offers device models no bus-reset notification to trigger
    # it, so the register test drives the entry point directly and
    # pins every consequence the datasheet prescribes. The case
    # name carries the direct-invocation qualifier for the same
    # reason (fix-plan TST-5).
    Execute Command             usbd OnBusReset

    # EVENTS_USBRESET (0x100) is generated.
    ${x}=  Execute Command      usbd ReadDoubleWord 0x100
    Should Be Equal As Numbers  ${x}   0x1
    # USBADDR returns to 0.
    ${x}=  Execute Command      usbd ReadDoubleWord 0x470
    Should Be Equal As Numbers  ${x}   0x0
    # EPINEN/EPOUTEN return to their reset values (EP0 only).
    ${x}=  Execute Command      usbd ReadDoubleWord 0x510
    Should Be Equal As Numbers  ${x}   0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x514
    Should Be Equal As Numbers  ${x}   0x1
    # Endpoint status, data status, halt state and the standing
    # AMOUNT all clear.
    ${x}=  Execute Command      usbd ReadDoubleWord 0x468
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x444
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x61C
    Should Be Equal As Numbers  ${x}   0x0
    # The forced toggle is gone: selecting EP2 OUT with Nop reads
    # DATA0 again (0x102, not 0x202).
    Execute Command             usbd WriteDoubleWord 0x50C 0x2
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x102
    # INTEN is not a bus-reset effect and survives.
    ${x}=  Execute Command      usbd ReadDoubleWord 0x300
    Should Be Equal As Numbers  ${x}   0x1c01407

Should Deliver Host OUT Data To RAM And Fill SIZE EPOUT
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # ENABLE the peripheral and EPOUT1 (product specification:
    # ENABLE 0x500, EPOUTEN 0x514; EPOUT[n] triples at
    # 0x700 + 0x14*n, SIZE.EPOUT[n] at 0x4A0 + 4*n). Host writes
    # to a disabled OUT endpoint are not accepted, as on silicon.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x514 0x2
    Execute Command             usbd WriteDoubleWord 0x714 0x20003000
    Execute Command             usbd WriteDoubleWord 0x718 0x40

    # Deliver a 5-byte host OUT transfer through the model's own
    # IUSBConnection (see NRF52840_USBD.py): the same entry a
    # USBConnector-attached host controller uses, so the bytes
    # travel the genuine host path inside renode-test.
    Execute Command             include @tests/peripherals/NRF52840_USBD.py
    Execute Command             usbd_host_write 1 5 0x42EFBEADDE

    # SIZE.EPOUT[1] holds the arrived length before the endpoint
    # is armed, as on silicon.
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A4
    Should Be Equal As Numbers  ${x}   0x5

    # Arming the endpoint delivers the payload to RAM at PTR and
    # sets AMOUNT to the delivered count.
    Execute Command             usbd WriteDoubleWord 0x02C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x71C
    Should Be Equal As Numbers  ${x}   0x5
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20003000
    Should Be Equal As Numbers  ${x}   0xEFBEADDE
    ${x}=  Execute Command      sysbus ReadByte 0x20003004
    Should Be Equal As Numbers  ${x}   0x42

Should Raise The IRQ Line Only For Enabled Events
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # The USBD has a single interrupt output (the model's GPIO IRQ,
    # wired to nvic@39 by the platform file): it is asserted while
    # at least one event is both raised and enabled in INTEN, and
    # dropped otherwise. What is observed here is that line at the
    # peripheral's IRQ output - the signal the NVIC input receives.
    # INTEN bit positions are the SVD's: ENDEPIN1 = bit 3,
    # ENDEPIN2 = bit 4, USBEVENT = bit 22.
    ${irq}=  Execute Command    usbd IRQ IsSet
    Should Contain              ${irq}   False

    # The transfers below need the peripheral enabled (fix-plan
    # TST-12): ENABLE is written once, up front. Its own
    # EVENTCAUSE.READY / EVENTS_USBEVENT consequence is exercised
    # by the final leg, which re-arms it explicitly.
    Execute Command             usbd WriteDoubleWord 0x500 0x1

    # Drive an EPIN2 transfer with INTEN fully clear: the
    # completion event registers (ENDEPIN2 at 0x110), but the line
    # stays low - an event alone does not raise an interrupt.
    Execute Command             usbd WriteDoubleWord 0x510 0x4
    Execute Command             usbd WriteDoubleWord 0x628 0x20005000
    Execute Command             usbd WriteDoubleWord 0x62C 0x8
    Execute Command             usbd WriteDoubleWord 0x00C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x110
    Should Be Equal As Numbers  ${x}   0x1
    ${irq}=  Execute Command    usbd IRQ IsSet
    Should Contain              ${irq}   False

    # Clear the events and enable a *different* endpoint's bit
    # (ENDEPIN1, bit 3): the enable is per event, so an EPIN2
    # completion still does not raise the line.
    Execute Command             usbd WriteDoubleWord 0x110 0x0
    Execute Command             usbd WriteDoubleWord 0x104 0x0
    Execute Command             usbd WriteDoubleWord 0x160 0x0
    Execute Command             usbd WriteDoubleWord 0x300 0x8
    Execute Command             usbd WriteDoubleWord 0x00C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x110
    Should Be Equal As Numbers  ${x}   0x1
    ${irq}=  Execute Command    usbd IRQ IsSet
    Should Contain              ${irq}   False

    # Enable ENDEPIN2 itself (bit 4): the same transfer now raises
    # the line, and clearing the event register drops it again
    # (the still-standing STARTED / EPDATA events are not enabled,
    # so they do not hold the line).
    Execute Command             usbd WriteDoubleWord 0x110 0x0
    Execute Command             usbd WriteDoubleWord 0x104 0x0
    Execute Command             usbd WriteDoubleWord 0x160 0x0
    Execute Command             usbd WriteDoubleWord 0x300 0x10
    Execute Command             usbd WriteDoubleWord 0x00C 0x1
    ${irq}=  Execute Command    usbd IRQ IsSet
    Should Contain              ${irq}   True
    Execute Command             usbd WriteDoubleWord 0x110 0x0
    ${irq}=  Execute Command    usbd IRQ IsSet
    Should Contain              ${irq}   False

    # A non-endpoint event behaves the same way: with only USBEVENT
    # enabled (bit 22), writing ENABLE sets EVENTCAUSE.READY, which
    # raises EVENTS_USBEVENT (0x158) and asserts the line; clearing
    # the event drops it. ENABLE was already written at the top of
    # this case (fix-plan TST-12), so the leg first re-arms from a
    # clean slate - ENABLE dropped, the standing USBEVENT event
    # and READY cleared - and the raise below is this leg's own.
    Execute Command             usbd WriteDoubleWord 0x500 0x0
    Execute Command             usbd WriteDoubleWord 0x158 0x0
    Execute Command             usbd WriteDoubleWord 0x400 0x800
    Execute Command             usbd WriteDoubleWord 0x300 0x400000
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x158
    Should Be Equal As Numbers  ${x}   0x1
    ${irq}=  Execute Command    usbd IRQ IsSet
    Should Contain              ${irq}   True
    Execute Command             usbd WriteDoubleWord 0x158 0x0
    ${irq}=  Execute Command    usbd IRQ IsSet
    Should Contain              ${irq}   False

Should Deliver IN Data To The Host Intact
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # The IN direction of the data-integrity pair (the OUT
    # direction is the host-OUT case above): seed RAM with a known
    # pattern, let the model's EasyDMA move it, and read what the
    # host side actually received through the model's own
    # IUSBConnection (see NRF52840_USBD.py: the read helper lands
    # the received bytes in a capture buffer in RAM - the host
    # application's receive buffer - and this case asserts them
    # there). 13 bytes: not a multiple of a word or of the 64-byte
    # packet size, so the tail is exercised, not just full words.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x510 0x4
    Execute Command             sysbus WriteByte 0x20005000 0x10
    Execute Command             sysbus WriteByte 0x20005001 0x32
    Execute Command             sysbus WriteByte 0x20005002 0x54
    Execute Command             sysbus WriteByte 0x20005003 0x76
    Execute Command             sysbus WriteByte 0x20005004 0x98
    Execute Command             sysbus WriteByte 0x20005005 0xBA
    Execute Command             sysbus WriteByte 0x20005006 0xDC
    Execute Command             sysbus WriteByte 0x20005007 0xFE
    Execute Command             sysbus WriteByte 0x20005008 0x01
    Execute Command             sysbus WriteByte 0x20005009 0x23
    Execute Command             sysbus WriteByte 0x2000500A 0x45
    Execute Command             sysbus WriteByte 0x2000500B 0x67
    Execute Command             sysbus WriteByte 0x2000500C 0x89
    Execute Command             usbd WriteDoubleWord 0x628 0x20005000
    Execute Command             usbd WriteDoubleWord 0x62C 0xD
    Execute Command             usbd WriteDoubleWord 0x00C 0x1

    Execute Command             include @tests/peripherals/NRF52840_USBD.py
    Execute Command             usbd_host_read 2 13 0x20006000

    # The received bytes are the seeded pattern, byte for byte.
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20006000
    Should Be Equal As Numbers  ${x}   0x76543210
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20006004
    Should Be Equal As Numbers  ${x}   0xFEDCBA98
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20006008
    Should Be Equal As Numbers  ${x}   0x67452301
    ${x}=  Execute Command      sysbus ReadByte 0x2000600C
    Should Be Equal As Numbers  ${x}   0x89

    # And the bookkeeping agrees with the moved bytes: AMOUNT
    # (0x630) counts them, ENDEPIN2 (0x110) fired, and
    # EPDATASTATUS bit 2 is set.
    ${x}=  Execute Command      usbd ReadDoubleWord 0x630
    Should Be Equal As Numbers  ${x}   0xD
    ${x}=  Execute Command      usbd ReadDoubleWord 0x110
    Should Be Equal As Numbers  ${x}   0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x4

Should Fill SIZE EPOUT And Set OUT Status On Every Bulk Endpoint
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # The host-OUT route (NRF52840_USBD.py) exercised per endpoint,
    # not just on EPOUT1: a host write of n+1 bytes to EPOUT[n]
    # (payload: the byte 0x11*n repeated) fills SIZE.EPOUT[n]
    # (0x4A0 + 4*n) on arrival; arming the endpoint then delivers
    # the bytes to RAM at PTR, counts them in AMOUNT, and sets the
    # endpoint's EPSTATUS / EPDATASTATUS bits (OUT halves at bits
    # 16+n / 16+n) - which clear by writing 1, as on silicon.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x514 0xFE
    Execute Command             include @tests/peripherals/NRF52840_USBD.py

    Execute Command             usbd WriteDoubleWord 0x714 0x20021000
    Execute Command             usbd WriteDoubleWord 0x718 0x40
    Execute Command             usbd WriteDoubleWord 0x728 0x20022000
    Execute Command             usbd WriteDoubleWord 0x72C 0x40
    Execute Command             usbd WriteDoubleWord 0x73C 0x20023000
    Execute Command             usbd WriteDoubleWord 0x740 0x40
    Execute Command             usbd WriteDoubleWord 0x750 0x20024000
    Execute Command             usbd WriteDoubleWord 0x754 0x40
    Execute Command             usbd WriteDoubleWord 0x764 0x20025000
    Execute Command             usbd WriteDoubleWord 0x768 0x40
    Execute Command             usbd WriteDoubleWord 0x778 0x20026000
    Execute Command             usbd WriteDoubleWord 0x77C 0x40
    Execute Command             usbd WriteDoubleWord 0x78C 0x20027000
    Execute Command             usbd WriteDoubleWord 0x790 0x40

    Execute Command             usbd_host_write 1 2 0x1111111111111111
    Execute Command             usbd_host_write 2 3 0x2222222222222222
    Execute Command             usbd_host_write 3 4 0x3333333333333333
    Execute Command             usbd_host_write 4 5 0x4444444444444444
    Execute Command             usbd_host_write 5 6 0x5555555555555555
    Execute Command             usbd_host_write 6 7 0x6666666666666666
    Execute Command             usbd_host_write 7 8 0x7777777777777777

    # SIZE.EPOUT[n] holds each arrived length before any endpoint
    # is armed.
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A4
    Should Be Equal As Numbers  ${x}   0x2
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A8
    Should Be Equal As Numbers  ${x}   0x3
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4AC
    Should Be Equal As Numbers  ${x}   0x4
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4B0
    Should Be Equal As Numbers  ${x}   0x5
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4B4
    Should Be Equal As Numbers  ${x}   0x6
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4B8
    Should Be Equal As Numbers  ${x}   0x7
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4BC
    Should Be Equal As Numbers  ${x}   0x8

    # Arm every endpoint: AMOUNT counts the delivered bytes and
    # the payload lands at each PTR (first and last byte checked
    # per endpoint, one full word on EPOUT7).
    Execute Command             usbd WriteDoubleWord 0x02C 0x1
    Execute Command             usbd WriteDoubleWord 0x030 0x1
    Execute Command             usbd WriteDoubleWord 0x034 0x1
    Execute Command             usbd WriteDoubleWord 0x038 0x1
    Execute Command             usbd WriteDoubleWord 0x03C 0x1
    Execute Command             usbd WriteDoubleWord 0x040 0x1
    Execute Command             usbd WriteDoubleWord 0x044 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x71C
    Should Be Equal As Numbers  ${x}   0x2
    ${x}=  Execute Command      usbd ReadDoubleWord 0x730
    Should Be Equal As Numbers  ${x}   0x3
    ${x}=  Execute Command      usbd ReadDoubleWord 0x744
    Should Be Equal As Numbers  ${x}   0x4
    ${x}=  Execute Command      usbd ReadDoubleWord 0x758
    Should Be Equal As Numbers  ${x}   0x5
    ${x}=  Execute Command      usbd ReadDoubleWord 0x76C
    Should Be Equal As Numbers  ${x}   0x6
    ${x}=  Execute Command      usbd ReadDoubleWord 0x780
    Should Be Equal As Numbers  ${x}   0x7
    ${x}=  Execute Command      usbd ReadDoubleWord 0x794
    Should Be Equal As Numbers  ${x}   0x8
    ${x}=  Execute Command      sysbus ReadByte 0x20021000
    Should Be Equal As Numbers  ${x}   0x11
    ${x}=  Execute Command      sysbus ReadByte 0x20021001
    Should Be Equal As Numbers  ${x}   0x11
    ${x}=  Execute Command      sysbus ReadByte 0x20022000
    Should Be Equal As Numbers  ${x}   0x22
    ${x}=  Execute Command      sysbus ReadByte 0x20022002
    Should Be Equal As Numbers  ${x}   0x22
    ${x}=  Execute Command      sysbus ReadByte 0x20023000
    Should Be Equal As Numbers  ${x}   0x33
    ${x}=  Execute Command      sysbus ReadByte 0x20023003
    Should Be Equal As Numbers  ${x}   0x33
    ${x}=  Execute Command      sysbus ReadByte 0x20024000
    Should Be Equal As Numbers  ${x}   0x44
    ${x}=  Execute Command      sysbus ReadByte 0x20024004
    Should Be Equal As Numbers  ${x}   0x44
    ${x}=  Execute Command      sysbus ReadByte 0x20025000
    Should Be Equal As Numbers  ${x}   0x55
    ${x}=  Execute Command      sysbus ReadByte 0x20025005
    Should Be Equal As Numbers  ${x}   0x55
    ${x}=  Execute Command      sysbus ReadByte 0x20026000
    Should Be Equal As Numbers  ${x}   0x66
    ${x}=  Execute Command      sysbus ReadByte 0x20026006
    Should Be Equal As Numbers  ${x}   0x66
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20027000
    Should Be Equal As Numbers  ${x}   0x77777777
    ${x}=  Execute Command      sysbus ReadByte 0x20027007
    Should Be Equal As Numbers  ${x}   0x77

    # The OUT halves of EPSTATUS and EPDATASTATUS carry exactly
    # the seven completed endpoints (bits 17-23), and both clear
    # by writing 1 to the bits.
    ${x}=  Execute Command      usbd ReadDoubleWord 0x468
    Should Be Equal As Numbers  ${x}   0xFE0000
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0xFE0000
    Execute Command             usbd WriteDoubleWord 0x46C 0xFE0000
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x468 0xFE0000
    ${x}=  Execute Command      usbd ReadDoubleWord 0x468
    Should Be Equal As Numbers  ${x}   0x0

Should Reflect Per-Endpoint Halt State In HALTED
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # The EP0 stall case above covers the control endpoint; the
    # HALTED registers are per endpoint (HALTED.EPIN[n] at
    # 0x420 + 4*n, HALTED.EPOUT[n] at 0x444 + 4*n) and the EPSTALL
    # register (0x518: EP bits 0-2, IO bit 7, STALL bit 8) selects
    # any of them. Stall EPIN2 (0x182): only its own HALTED
    # register reports the halt - neighbours and the opposite
    # direction stay clear.
    ${x}=  Execute Command      usbd ReadDoubleWord 0x428
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x518 0x182
    ${x}=  Execute Command      usbd ReadDoubleWord 0x428
    Should Be Equal As Numbers  ${x}   0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x424
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x42C
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x44C
    Should Be Equal As Numbers  ${x}   0x0
    # Unstall (STALL=0, 0x82) clears it again.
    Execute Command             usbd WriteDoubleWord 0x518 0x82
    ${x}=  Execute Command      usbd ReadDoubleWord 0x428
    Should Be Equal As Numbers  ${x}   0x0

    # Stall EPOUT5 (0x105): same isolation on the OUT side.
    Execute Command             usbd WriteDoubleWord 0x518 0x105
    ${x}=  Execute Command      usbd ReadDoubleWord 0x458
    Should Be Equal As Numbers  ${x}   0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x454
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x45C
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x434
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x518 0x5
    ${x}=  Execute Command      usbd ReadDoubleWord 0x458
    Should Be Equal As Numbers  ${x}   0x0

Should Store Only The Defined SHORTS Bits
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # SHORTS (0x200) has five defined bits in the SVD (bits 0-4);
    # the rest are reserved and must not stick. Storage is all
    # that is pinned here: the shortcuts themselves are not
    # implemented in the model (the synchronous register model has
    # no task/event wiring for them - a stated limitation), so
    # nothing about shortcut *behaviour* is asserted.
    Execute Command             usbd WriteDoubleWord 0x200 0x15
    ${x}=  Execute Command      usbd ReadDoubleWord 0x200
    Should Be Equal As Numbers  ${x}   0x15
    Execute Command             usbd WriteDoubleWord 0x200 0xFFFFFFFF
    ${x}=  Execute Command      usbd ReadDoubleWord 0x200
    Should Be Equal As Numbers  ${x}   0x1F
    Execute Command             usbd WriteDoubleWord 0x200 0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x200
    Should Be Equal As Numbers  ${x}   0x0

Should Not Complete Transfers While The Peripheral Is Disabled
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # The peripheral-level gate (fix-plan MOD-2, case added by
    # fix-plan TST-12): EPINEN/EPOUTEN are set below, but ENABLE
    # (0x500) is never written, so the USBD is off - no task
    # starts a transfer, nothing completes, and host data is
    # dropped, not buffered for a later enable (the pipe layer
    # has no NAK/retry signal; the drop is the model's stated
    # choice). The endpoint-level gate has its own case above
    # (Should Not Complete Transfers On Disabled Endpoints).
    Execute Command             usbd WriteDoubleWord 0x510 0x2
    Execute Command             usbd WriteDoubleWord 0x514 0x2
    Execute Command             usbd WriteDoubleWord 0x614 0x20002000
    Execute Command             usbd WriteDoubleWord 0x618 0x08
    Execute Command             usbd WriteDoubleWord 0x008 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x61C
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x10C
    Should Be Equal As Numbers  ${x}   0x0

    # A host write while disabled is dropped at the handler:
    # SIZE.EPOUT[1] (0x4A4) does not move, and arming the
    # endpoint afterwards delivers nothing.
    Execute Command             include @tests/peripherals/NRF52840_USBD.py
    Execute Command             usbd_host_write 1 5 0x42EFBEADDE
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A4
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x714 0x20003000
    Execute Command             usbd WriteDoubleWord 0x718 0x40
    Execute Command             usbd WriteDoubleWord 0x02C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x71C
    Should Be Equal As Numbers  ${x}   0x0

    # Writing ENABLE is the only missing step: the same IN
    # transfer now completes, proving the gate - not some other
    # state - was the blocker.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x400
    Should Be Equal As Numbers  ${x}   0x800
    Execute Command             usbd WriteDoubleWord 0x008 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x61C
    Should Be Equal As Numbers  ${x}   0x08
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x2

Should Drop A SETUP Data Stage While The Peripheral Is Disabled
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # The fourth data-ingress path (fix-plan MOD-2b, the Phase 2
    # readiness review's surviving finding): a SETUP packet that
    # carries an OUT data stage. The SETUP packet itself is
    # always accepted - it lands in the SETUP registers and
    # raises EVENTS_EP0SETUP, disabled or not - but its data
    # stage is host data offered to EP0's OUT endpoint, and
    # takes the same ENABLE / endpoint-enable gating as the
    # other three paths (fix-plan MOD-2 / MOD-5): dropped,
    # not buffered, SIZE.EPOUT[0] unchanged. (The gate's halt
    # leg is pinned separately below since SF-8, 2026-12-19:
    # a SETUP token ends an EP0 stall, so the stall-ending
    # SETUP's own stage is served.) Before MOD-2b this
    # path buffered the stage unconditionally, and the bytes
    # were delivered later, once the peripheral was enabled.
    Execute Command             sysbus WriteDoubleWord 0x20004000 0xA5A5A5A5
    Execute Command             usbd WriteDoubleWord 0x700 0x20004000
    Execute Command             usbd WriteDoubleWord 0x704 0x40
    Execute Command             include @tests/peripherals/NRF52840_USBD.py
    Execute Command             usbd_host_setup_write 5 0x42EFBEADDE

    # The packet landed as constructed (BMREQUESTTYPE 0x480 =
    # 0x40: vendor, host-to-device, device recipient; WLENGTHL
    # 0x498 = 5) and EP0SETUP (0x15C) fired - but the data stage
    # went nowhere: SIZE.EPOUT[0] (0x4A0) is still 0.
    ${x}=  Execute Command      usbd ReadDoubleWord 0x15C
    Should Be Equal As Numbers  ${x}   0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x480
    Should Be Equal As Numbers  ${x}   0x40
    ${x}=  Execute Command      usbd ReadDoubleWord 0x498
    Should Be Equal As Numbers  ${x}   0x5
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A0
    Should Be Equal As Numbers  ${x}   0x0

    # Enable the peripheral and arm EP0 OUT: nothing was
    # buffered, so nothing is delivered - AMOUNT 0, no
    # EP0DATADONE (0x128), and the RAM sentinel survives.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x028 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x708
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x128
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20004000
    Should Be Equal As Numbers  ${x}   0xA5A5A5A5

    # The same stage with the peripheral enabled is buffered
    # and delivered normally: SIZE.EPOUT[0] fills on arrival,
    # and arming delivers the payload to RAM.
    Execute Command             usbd_host_setup_write 5 0x42EFBEADDE
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A0
    Should Be Equal As Numbers  ${x}   0x5
    Execute Command             usbd WriteDoubleWord 0x028 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x708
    Should Be Equal As Numbers  ${x}   0x5
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20004000
    Should Be Equal As Numbers  ${x}   0xEFBEADDE
    ${x}=  Execute Command      sysbus ReadByte 0x20004004
    Should Be Equal As Numbers  ${x}   0x42
    ${x}=  Execute Command      usbd ReadDoubleWord 0x128
    Should Be Equal As Numbers  ${x}   0x1

    # The halt leg of this gate is pinned by its own case
    # below ("Should Serve A SETUP Data Stage That Ends An EP0
    # Stall"): since the SF fix run (2026-12-19, SF-8) the halt
    # leg no longer drops - a SETUP token ends an EP0 stall, so
    # the data stage of the very SETUP that ends the stall is
    # served. The ENABLE and EPOUTEN legs above are unaffected
    # and still pin their drops.

Should Serve A SETUP Data Stage That Ends An EP0 Stall
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # The halt leg of the MOD-2b gate, re-pinned by the SF fix
    # run (2026-12-19, SF-8). LB-2 part 2's own cited rule is
    # that a SETUP token ends an EP0 stall; the data stage of a
    # control transfer is transacted after its SETUP token, so
    # the stage carried by the very SETUP that ends a stall is
    # judged against the post-SETUP state and is SERVED, not
    # dropped. Before SF-8 the gate read the halt flags as they
    # stood before the SETUP and dropped this stage, while the
    # sibling LB-2 case proved IN transfers armed after the same
    # SETUP were served. The silicon behaviour is UNVERIFIED;
    # this fix makes the model internally consistent with LB-2's
    # own cited rule (a SETUP token ends an EP0 stall). The
    # ENABLE and EPOUTEN legs of the gate are unaffected and
    # keep pinning their drops in the case above.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x514 0x1
    Execute Command             sysbus WriteDoubleWord 0x20004000 0xA5A5A5A5
    Execute Command             usbd WriteDoubleWord 0x700 0x20004000
    Execute Command             usbd WriteDoubleWord 0x704 0x40
    Execute Command             include @tests/peripherals/NRF52840_USBD.py

    # A first stage is buffered and delivered normally, leaving
    # SIZE.EPOUT[0] standing at 5.
    Execute Command             usbd_host_setup_write 5 0x42EFBEADDE
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A0
    Should Be Equal As Numbers  ${x}   0x5
    Execute Command             usbd WriteDoubleWord 0x028 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x708
    Should Be Equal As Numbers  ${x}   0x5
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20004000
    Should Be Equal As Numbers  ${x}   0xEFBEADDE

    # Stall EP0 OUT (EPSTALL 0x518 = 0x100): HALTED.EPOUT0
    # (0x444) reads 1.
    Execute Command             usbd WriteDoubleWord 0x518 0x100
    ${x}=  Execute Command      usbd ReadDoubleWord 0x444
    Should Be Equal As Numbers  ${x}   0x1

    # The stall-ending SETUP's own 3-byte data stage is served:
    # the packet lands (WLENGTHL now reads 3), the stall is over
    # (HALTED.EPOUT0 reads 0), SIZE.EPOUT[0] takes the new
    # stage's length, and arming EP0 OUT delivers its bytes.
    Execute Command             usbd_host_setup_write 3 0x030201
    ${x}=  Execute Command      usbd ReadDoubleWord 0x498
    Should Be Equal As Numbers  ${x}   0x3
    ${x}=  Execute Command      usbd ReadDoubleWord 0x444
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A0
    Should Be Equal As Numbers  ${x}   0x3
    Execute Command             usbd WriteDoubleWord 0x028 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x708
    Should Be Equal As Numbers  ${x}   0x3
    # The 3 new bytes land at RAM+0..2; RAM+3 keeps the first
    # stage's fourth byte (0xEF).
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20004000
    Should Be Equal As Numbers  ${x}   0xEF030201

Should Apply SET_ADDRESS From A Setup Packet
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # SET_ADDRESS exercised end to end in-suite (fix-plan
    # TST-15): the register route cannot express it - the SETUP
    # registers and USBADDR are read-only views - so the packet
    # is delivered through the driver's setup pipe, the core's
    # own USBPipeSetupEp0, and the address lands in USBADDR
    # (0x470). The timing shape (the register updates when the
    # packet is handled) is the silicon's own and is documented
    # in the model, settled by fix-plan ADJ-1; what is pinned
    # here is the landing, not a bus-level stage order the pipe
    # cannot express. Address assignment as part of a full
    # enumeration remains the enumeration test's ground.
    Execute Command             include @tests/peripherals/NRF52840_USBD.py
    Execute Command             usbd_host_setup_only 0x00 0x05 0x07
    ${x}=  Execute Command      usbd ReadDoubleWord 0x15C
    Should Be Equal As Numbers  ${x}   0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x484
    Should Be Equal As Numbers  ${x}   0x5
    ${x}=  Execute Command      usbd ReadDoubleWord 0x488
    Should Be Equal As Numbers  ${x}   0x7
    ${x}=  Execute Command      usbd ReadDoubleWord 0x470
    Should Be Equal As Numbers  ${x}   0x7

Should Not Transfer On A Halted Endpoint
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # The transfer-attempt companion to the halt-state cases
    # (fix-plan TST-13, behaviour from fix-plan MOD-5): a halted
    # endpoint completes no transfers and moves no data, in
    # either direction. The HALTED cases above pin the state;
    # this case attempts the transfers.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x510 0x4
    Execute Command             sysbus WriteDoubleWord 0x20002000 0x11223344
    Execute Command             usbd WriteDoubleWord 0x628 0x20002000
    Execute Command             usbd WriteDoubleWord 0x62C 0x08

    # Stall EPIN2 (EPSTALL 0x518: EP=2, IO=1, STALL=1 -> 0x182)
    # and trigger the transfer: AMOUNT stays 0, no completion
    # event (ENDEPIN2, 0x110), no data-status bit.
    Execute Command             usbd WriteDoubleWord 0x518 0x182
    ${x}=  Execute Command      usbd ReadDoubleWord 0x428
    Should Be Equal As Numbers  ${x}   0x1
    Execute Command             usbd WriteDoubleWord 0x00C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x630
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x110
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x0

    # Unstall (0x82): the same transfer completes - the halt,
    # not the setup, was the blocker.
    Execute Command             usbd WriteDoubleWord 0x518 0x82
    Execute Command             usbd WriteDoubleWord 0x00C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x630
    Should Be Equal As Numbers  ${x}   0x08
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x4

    # The OUT direction: stall EPOUT1 (EP=1, IO=0, STALL=1 ->
    # 0x101). A host write is not accepted (SIZE.EPOUT[1]
    # stays 0); after unstall (0x1) the same write is accepted
    # and delivered.
    Execute Command             usbd WriteDoubleWord 0x514 0x2
    Execute Command             usbd WriteDoubleWord 0x714 0x20003000
    Execute Command             usbd WriteDoubleWord 0x718 0x40
    Execute Command             usbd WriteDoubleWord 0x518 0x101
    Execute Command             include @tests/peripherals/NRF52840_USBD.py
    Execute Command             usbd_host_write 1 5 0x42EFBEADDE
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A4
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x518 0x1
    Execute Command             usbd_host_write 1 5 0x42EFBEADDE
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A4
    Should Be Equal As Numbers  ${x}   0x5
    Execute Command             usbd WriteDoubleWord 0x02C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x71C
    Should Be Equal As Numbers  ${x}   0x5
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20003000
    Should Be Equal As Numbers  ${x}   0xEFBEADDE

Should Complete A Host Zero-Length OUT Packet As A Transfer
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # A host zero-length packet is a real transfer, not an
    # absence of one (fix-plan TST-2): it must be separable
    # from "nothing happened" (the never-happened case above,
    # where arming an empty endpoint sets nothing). The
    # separation used here: a preceding real reception leaves
    # SIZE.EPOUT[1] standing at 5; the ZLP is a new reception,
    # so SIZE.EPOUT[1] moves to 0 - and arming then completes
    # the empty transfer: AMOUNT 0, but the status bits and
    # completion events are set.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x514 0x2
    Execute Command             usbd WriteDoubleWord 0x714 0x20003000
    Execute Command             usbd WriteDoubleWord 0x718 0x40
    Execute Command             include @tests/peripherals/NRF52840_USBD.py
    Execute Command             usbd_host_write 1 5 0x42EFBEADDE
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A4
    Should Be Equal As Numbers  ${x}   0x5
    Execute Command             usbd WriteDoubleWord 0x02C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x71C
    Should Be Equal As Numbers  ${x}   0x5

    # Clear the completion bookkeeping so the ZLP's own
    # completion is what the assertions below see.
    Execute Command             usbd WriteDoubleWord 0x46C 0x20000
    Execute Command             usbd WriteDoubleWord 0x468 0x20000
    Execute Command             usbd WriteDoubleWord 0x134 0x0
    Execute Command             usbd WriteDoubleWord 0x160 0x0

    Execute Command             usbd_host_write 1 0 0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A4
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x02C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x71C
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x20000
    ${x}=  Execute Command      usbd ReadDoubleWord 0x468
    Should Be Equal As Numbers  ${x}   0x20000
    ${x}=  Execute Command      usbd ReadDoubleWord 0x134
    Should Be Equal As Numbers  ${x}   0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x160
    Should Be Equal As Numbers  ${x}   0x1
    # And no byte was written: the earlier payload still stands.
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20003000
    Should Be Equal As Numbers  ${x}   0xEFBEADDE

Should Complete A Zero-Length IN Transfer
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # A zero-length IN transfer completes as a transfer
    # (fix-plan TST-2, behaviour from fix-plan MOD-15): MAXCNT
    # = 0 is how firmware sends a ZLP deliberately (e.g. to
    # terminate an exact-multiple transfer). What is pinned
    # here is the model's completion - AMOUNT 0 with the
    # completion event and data-status bit set, where the
    # never-happened case above sets none of them - and the
    # data toggle advancing by one, like any single packet
    # (MOD-11). The packet's arrival at a host reader is NOT
    # asserted, and cannot be on this route: the model hands
    # the empty packet to the pipe (MOD-15), but the core's
    # USBEndpoint.DeviceWrite discards zero-length writes -
    # its chunking loop enqueues nothing for an empty input -
    # so no host-side read can observe it. That is a core
    # limitation, recorded in the verification record; it is
    # not silently claimed here.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x510 0x4
    Execute Command             usbd WriteDoubleWord 0x628 0x20005000
    Execute Command             usbd WriteDoubleWord 0x62C 0x0
    Execute Command             usbd WriteDoubleWord 0x50C 0x82
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x182
    Execute Command             usbd WriteDoubleWord 0x00C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x630
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x110
    Should Be Equal As Numbers  ${x}   0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x46C
    Should Be Equal As Numbers  ${x}   0x4
    Execute Command             usbd WriteDoubleWord 0x50C 0x82
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x282

Should Advance Data Toggles Per Packet, Not Per Transfer
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # The toggle advance is per packet on the wire (USB 2.0
    # section 8.6; fix-plan TST-3, behaviour from fix-plan
    # MOD-11): a 127-byte transfer - the largest a single
    # EasyDMA arming can express, MAXCNT being a 7-bit field -
    # moves as two packets (64 + 63), so the toggle advances
    # twice, net DATA0 again, where a per-transfer rule would
    # leave it at DATA1. The register face is the DTOGGLE
    # case's ground; this case pins the advance rule over
    # multi-packet and boundary transfers.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x510 0x8
    Execute Command             include @tests/peripherals/NRF52840_USBD.py

    # 127 bytes on EPIN3: seed a flat pattern, transfer, and
    # read the toggle back through a Nop selection (0x83).
    Execute Command             sysbus WriteDoubleWord 0x20002000 0xA5A5A5A5
    Execute Command             sysbus WriteDoubleWord 0x2000207C 0xA5A5A5A5
    Execute Command             usbd WriteDoubleWord 0x63C 0x20002000
    Execute Command             usbd WriteDoubleWord 0x640 0x7F
    Execute Command             usbd WriteDoubleWord 0x50C 0x83
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x183
    Execute Command             usbd WriteDoubleWord 0x010 0x1
    Execute Command             usbd_host_read 3 127 0x20006000
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20006000
    Should Be Equal As Numbers  ${x}   0xA5A5A5A5
    ${x}=  Execute Command      sysbus ReadByte 0x2000607E
    Should Be Equal As Numbers  ${x}   0xA5
    Execute Command             usbd WriteDoubleWord 0x50C 0x83
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x183

    # Exactly 64 bytes on EPIN1 is exactly one packet: the
    # toggle advances once, to DATA1 (Nop selection 0x81).
    Execute Command             usbd WriteDoubleWord 0x510 0xA
    Execute Command             usbd WriteDoubleWord 0x614 0x20001800
    Execute Command             usbd WriteDoubleWord 0x618 0x40
    Execute Command             usbd WriteDoubleWord 0x008 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x61C
    Should Be Equal As Numbers  ${x}   0x40
    Execute Command             usbd WriteDoubleWord 0x50C 0x81
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x281

    # The OUT direction, over two armings of a 100-byte write
    # with MAXCNT 64 (the MAXCNT truncation split): each arming
    # moves one packet, so EPOUT3's toggle flips per arming -
    # DATA1 after the first 64 bytes, DATA0 after the last 36.
    Execute Command             usbd WriteDoubleWord 0x514 0x8
    Execute Command             usbd WriteDoubleWord 0x73C 0x20023000
    Execute Command             usbd WriteDoubleWord 0x740 0x40
    Execute Command             usbd_host_write_fill 3 100 0x5A
    Execute Command             usbd WriteDoubleWord 0x50C 0x03
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x103
    Execute Command             usbd WriteDoubleWord 0x034 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x744
    Should Be Equal As Numbers  ${x}   0x40
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20023000
    Should Be Equal As Numbers  ${x}   0x5A5A5A5A
    Execute Command             usbd WriteDoubleWord 0x50C 0x03
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x203
    Execute Command             usbd WriteDoubleWord 0x034 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x744
    Should Be Equal As Numbers  ${x}   0x24
    ${x}=  Execute Command      sysbus ReadByte 0x20023024
    Should Be Equal As Numbers  ${x}   0x5A
    Execute Command             usbd WriteDoubleWord 0x50C 0x03
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x103

Should Let A Newer Host Write Replace Undelivered OUT Data
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # Back-to-back host writes before the firmware arms the
    # endpoint (fix-plan TST-4; the overwrite-warning path,
    # previously untested): the model's defined behaviour is
    # newest-write-wins - the second write replaces the buffered
    # first, SIZE.EPOUT follows the newest write, and only the
    # newest payload is ever delivered. On silicon the host
    # cannot overrun an unconsumed packet (NAK flow control);
    # the pipe layer has no NAK, so replacement is the model's
    # convergence, and it is pinned here rather than left
    # accidental. The same rule covers a write that arrives
    # while a partial delivery's remainder is still buffered.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x514 0x4
    Execute Command             usbd WriteDoubleWord 0x728 0x20022000
    Execute Command             usbd WriteDoubleWord 0x72C 0x40
    Execute Command             sysbus WriteDoubleWord 0x20022000 0xFFFFFFFF
    Execute Command             include @tests/peripherals/NRF52840_USBD.py

    Execute Command             usbd_host_write 2 5 0x42EFBEADDE
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A8
    Should Be Equal As Numbers  ${x}   0x5
    Execute Command             usbd_host_write 2 3 0x030201
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A8
    Should Be Equal As Numbers  ${x}   0x3
    Execute Command             usbd WriteDoubleWord 0x030 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x730
    Should Be Equal As Numbers  ${x}   0x3
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20022000
    Should Be Equal As Numbers  ${x}   0xFF030201

    # Second leg: a 100-byte write, one 64-byte arming (36
    # bytes remain buffered), then a new 4-byte write replaces
    # the remainder - the next arming delivers the 4 new bytes
    # at PTR, and the replaced remainder never lands (the
    # sentinel byte past the first arming's reach survives).
    Execute Command             sysbus WriteByte 0x20022040 0xEE
    Execute Command             usbd_host_write_fill 2 100 0x7B
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A8
    Should Be Equal As Numbers  ${x}   0x64
    Execute Command             usbd WriteDoubleWord 0x030 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x730
    Should Be Equal As Numbers  ${x}   0x40
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A8
    Should Be Equal As Numbers  ${x}   0x24
    Execute Command             usbd_host_write 2 4 0x0D0C0B0A
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A8
    Should Be Equal As Numbers  ${x}   0x4
    Execute Command             usbd WriteDoubleWord 0x030 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x730
    Should Be Equal As Numbers  ${x}   0x4
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20022000
    Should Be Equal As Numbers  ${x}   0x0D0C0B0A
    ${x}=  Execute Command      sysbus ReadByte 0x20022040
    Should Be Equal As Numbers  ${x}   0xEE

Should Hold SIZE EPOUT At The Last Received Size
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # The SIZE.EPOUT lifecycle, as adjudicated (fix-plan
    # TST-11, re-scoped by ADJ-2): the register is set on
    # reception, holds the last received size until the next
    # reception on that endpoint, and is cleared by nothing -
    # not by delivery, and not by a SETUP with no data stage.
    # (An earlier framing expected the EP0 size to vanish across
    # a data-less SETUP - a "ghost size". ADJ-2 refuted it: the
    # retained size is the datasheet behaviour, and this case
    # asserts it as such.) The one pipe-shaped divergence is
    # the remainder after a MAXCNT-capped partial delivery of a
    # multi-packet write, per fix-plan MOD-3.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x514 0x2
    Execute Command             usbd WriteDoubleWord 0x714 0x20003000
    Execute Command             usbd WriteDoubleWord 0x718 0x40
    Execute Command             include @tests/peripherals/NRF52840_USBD.py

    # Bulk leg: set on reception, unchanged by delivery.
    Execute Command             usbd_host_write 1 5 0x42EFBEADDE
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A4
    Should Be Equal As Numbers  ${x}   0x5
    Execute Command             usbd WriteDoubleWord 0x02C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x71C
    Should Be Equal As Numbers  ${x}   0x5
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A4
    Should Be Equal As Numbers  ${x}   0x5

    # A 100-byte write with MAXCNT 64: SIZE reads the whole
    # reception, then the buffered remainder (36) after the
    # capped delivery, and still 36 after the remainder itself
    # is delivered - a full delivery changes nothing.
    Execute Command             usbd_host_write_fill 1 100 0xC3
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A4
    Should Be Equal As Numbers  ${x}   0x64
    Execute Command             usbd WriteDoubleWord 0x02C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x71C
    Should Be Equal As Numbers  ${x}   0x40
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A4
    Should Be Equal As Numbers  ${x}   0x24
    Execute Command             usbd WriteDoubleWord 0x02C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x71C
    Should Be Equal As Numbers  ${x}   0x24
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A4
    Should Be Equal As Numbers  ${x}   0x24

    # EP0 leg: a SETUP-carried data stage sets SIZE.EPOUT[0];
    # delivery leaves it standing; and a second SETUP with no
    # data stage leaves it standing too - the retained size is
    # correct, asserted as such. (EPOUTEN is a full-mask write:
    # the bulk leg's 0x2 cleared EP0's reset-enabled bit, so
    # this leg re-enables EP0 alongside EP1 first - without it
    # the stage is dropped at the MOD-2b gate, correctly.)
    Execute Command             usbd WriteDoubleWord 0x514 0x3
    Execute Command             usbd WriteDoubleWord 0x700 0x20004000
    Execute Command             usbd WriteDoubleWord 0x704 0x40
    Execute Command             usbd_host_setup_write 5 0x42EFBEADDE
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A0
    Should Be Equal As Numbers  ${x}   0x5
    Execute Command             usbd WriteDoubleWord 0x028 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x708
    Should Be Equal As Numbers  ${x}   0x5
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20004000
    Should Be Equal As Numbers  ${x}   0xEFBEADDE
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A0
    Should Be Equal As Numbers  ${x}   0x5
    Execute Command             usbd_host_setup_only 0x40 0x42 0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x4A0
    Should Be Equal As Numbers  ${x}   0x5

Should Fail The Host Read When The Device Sends Surplus Data
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # The read helper's other failure direction (fix-plan
    # TST-1): asking the host side for fewer bytes than the
    # device sent is over-delivery, and usbd_host_read must
    # raise rather than truncate the tail away and pass. The
    # capture buffer keeps its sentinel - a failed read writes
    # nothing.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             usbd WriteDoubleWord 0x510 0x4
    Execute Command             sysbus WriteDoubleWord 0x20006000 0xDEADBEEF
    Execute Command             sysbus WriteByte 0x20005000 0x10
    Execute Command             sysbus WriteByte 0x20005001 0x32
    Execute Command             sysbus WriteByte 0x20005002 0x54
    Execute Command             sysbus WriteByte 0x20005003 0x76
    Execute Command             sysbus WriteByte 0x20005004 0x98
    Execute Command             sysbus WriteByte 0x20005005 0xBA
    Execute Command             sysbus WriteByte 0x20005006 0xDC
    Execute Command             sysbus WriteByte 0x20005007 0xFE
    Execute Command             sysbus WriteByte 0x20005008 0x01
    Execute Command             sysbus WriteByte 0x20005009 0x23
    Execute Command             sysbus WriteByte 0x2000500A 0x45
    Execute Command             sysbus WriteByte 0x2000500B 0x67
    Execute Command             sysbus WriteByte 0x2000500C 0x89
    Execute Command             usbd WriteDoubleWord 0x628 0x20005000
    Execute Command             usbd WriteDoubleWord 0x62C 0xD
    Execute Command             usbd WriteDoubleWord 0x00C 0x1
    Execute Command             include @tests/peripherals/NRF52840_USBD.py
    Run Keyword And Expect Error  *surplus data on EP2*
    ...                           Execute Command  usbd_host_read 2 8 0x20006000
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20006000
    Should Be Equal As Numbers  ${x}   0xDEADBEEF

Should Deliver A Multi-Packet EP0 IN Data Stage Whole
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # A control read whose data stage spans two EP0 packets
    # (fix-plan LB-2): the firmware arms EP0 one packet per
    # TASKS_STARTEPIN0, but the core's setup-response channel
    # takes the stage as one response - the host model behind it
    # reads its FIFO without re-polling the device, so delivering
    # the first packet alone ends the stage there (the gate's
    # "descriptor too short (expected 125, got 64)"). The model
    # therefore accumulates the stage and delivers it whole when
    # it completes. Before the fix, the first packet was
    # delivered on its own and the second went nowhere: the
    # mid-stage flush below read 64, not 0, and the final count
    # read 64, not 100.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             include @tests/peripherals/NRF52840_USBD.py
    Execute Command             usbd_fill_ram 0x20003000 100 0xA5
    Execute Command             usbd_fill_ram 0x20005000 256 0x0
    Execute Command             usbd_host_setup_read_begin 0xC0 0x42 100
    ${x}=  Execute Command      usbd ReadDoubleWord 0x15C
    Should Be Equal As Numbers  ${x}   0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x498
    Should Be Equal As Numbers  ${x}   0x64

    # Packet 1 (a full 64 bytes): AMOUNT completes per packet,
    # but nothing is delivered to the host yet - the stage is
    # not complete.
    Execute Command             usbd WriteDoubleWord 0x600 0x20003000
    Execute Command             usbd WriteDoubleWord 0x604 0x40
    Execute Command             usbd WriteDoubleWord 0x004 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x608
    Should Be Equal As Numbers  ${x}   0x40
    Execute Command             usbd_host_setup_read_flush 0x20005000
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20005100
    Should Be Equal As Numbers  ${x}   0x0

    # Packet 2 (the remaining 36 bytes, a short packet) completes
    # the stage: the whole 100 bytes arrive at once, packet 2's
    # bytes included (capture +64 was pre-cleared to 0 and reads
    # the pattern only if the second packet was delivered).
    Execute Command             usbd WriteDoubleWord 0x600 0x20003040
    Execute Command             usbd WriteDoubleWord 0x604 0x24
    Execute Command             usbd WriteDoubleWord 0x004 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x608
    Should Be Equal As Numbers  ${x}   0x24
    Execute Command             usbd_host_setup_read_flush 0x20005000
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20005100
    Should Be Equal As Numbers  ${x}   0x64
    ${x}=  Execute Command      sysbus ReadByte 0x20005000
    Should Be Equal As Numbers  ${x}   0xA5
    ${x}=  Execute Command      sysbus ReadByte 0x2000503F
    Should Be Equal As Numbers  ${x}   0xA5
    ${x}=  Execute Command      sysbus ReadByte 0x20005040
    Should Be Equal As Numbers  ${x}   0xA5
    ${x}=  Execute Command      sysbus ReadByte 0x20005063
    Should Be Equal As Numbers  ${x}   0xA5

Should Truncate A Multi-Packet EP0 IN Data Stage To wLength
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # The overrun boundary of the staged delivery (SF fix run
    # 2026-12-19, SF-7; board round 2, Pedant N1 / Realist
    # NEW-3): the firmware arms MORE than wLength - 64 + 64
    # against a wLength of 100. On the wire the host reads at
    # most wLength bytes (USB 2.0 section 8.5.3: a device must
    # not return more data than wLength), so the completed
    # delivery is exactly 100 bytes: packet 1 whole, and
    # packet 2's content correct up to the truncation point -
    # its remaining 28 bytes never arrive. Before SF-7 the
    # callback received the whole accumulated buffer and the
    # completed delivery read 128.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             include @tests/peripherals/NRF52840_USBD.py
    Execute Command             usbd_fill_ram 0x20003000 64 0xA5
    Execute Command             usbd_fill_ram 0x20003040 64 0x5A
    Execute Command             usbd_fill_ram 0x20005000 256 0x0
    Execute Command             usbd_host_setup_read_begin 0xC0 0x42 100

    # Packet 1 (a full 64 bytes): nothing is delivered
    # mid-stage - the stage is not complete.
    Execute Command             usbd WriteDoubleWord 0x600 0x20003000
    Execute Command             usbd WriteDoubleWord 0x604 0x40
    Execute Command             usbd WriteDoubleWord 0x004 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x608
    Should Be Equal As Numbers  ${x}   0x40
    Execute Command             usbd_host_setup_read_flush 0x20005000
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20005100
    Should Be Equal As Numbers  ${x}   0x0

    # Packet 2 (another full 64 bytes) overruns wLength: the
    # delivery completes at exactly 100 bytes, packet 1's last
    # byte at offset 63, packet 2's bytes at offsets 64..99.
    Execute Command             usbd WriteDoubleWord 0x600 0x20003040
    Execute Command             usbd WriteDoubleWord 0x604 0x40
    Execute Command             usbd WriteDoubleWord 0x004 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x608
    Should Be Equal As Numbers  ${x}   0x40
    Execute Command             usbd_host_setup_read_flush 0x20005000
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20005100
    Should Be Equal As Numbers  ${x}   0x64
    ${x}=  Execute Command      sysbus ReadByte 0x20005000
    Should Be Equal As Numbers  ${x}   0xA5
    ${x}=  Execute Command      sysbus ReadByte 0x2000503F
    Should Be Equal As Numbers  ${x}   0xA5
    ${x}=  Execute Command      sysbus ReadByte 0x20005040
    Should Be Equal As Numbers  ${x}   0x5A
    ${x}=  Execute Command      sysbus ReadByte 0x20005063
    Should Be Equal As Numbers  ${x}   0x5A

Should End A Multi-Packet EP0 IN Stage On A Zero-Length Packet
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # The other stage ending (fix-plan LB-2): wLength (200)
    # exceeds the stage the firmware actually sends - two full
    # packets and a zero-length packet. The ZLP is the wire's
    # end-of-stage signal for an exact-multiple stage, and the
    # accumulated 128 bytes are delivered when it arrives, not
    # before. Before the fix, the first packet was delivered
    # alone (the mid-stage flush read 64, not 0) and the rest
    # went nowhere.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             include @tests/peripherals/NRF52840_USBD.py
    Execute Command             usbd_fill_ram 0x20003000 128 0xA5
    Execute Command             usbd_fill_ram 0x20005000 256 0x0
    Execute Command             usbd_host_setup_read_begin 0xC0 0x42 200

    Execute Command             usbd WriteDoubleWord 0x600 0x20003000
    Execute Command             usbd WriteDoubleWord 0x604 0x40
    Execute Command             usbd WriteDoubleWord 0x004 0x1
    Execute Command             usbd WriteDoubleWord 0x600 0x20003040
    Execute Command             usbd WriteDoubleWord 0x604 0x40
    Execute Command             usbd WriteDoubleWord 0x004 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x608
    Should Be Equal As Numbers  ${x}   0x40
    Execute Command             usbd_host_setup_read_flush 0x20005000
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20005100
    Should Be Equal As Numbers  ${x}   0x0

    Execute Command             usbd WriteDoubleWord 0x600 0x20003080
    Execute Command             usbd WriteDoubleWord 0x604 0x0
    Execute Command             usbd WriteDoubleWord 0x004 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x608
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd_host_setup_read_flush 0x20005000
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20005100
    Should Be Equal As Numbers  ${x}   0x80
    ${x}=  Execute Command      sysbus ReadByte 0x2000507F
    Should Be Equal As Numbers  ${x}   0xA5

Should Serve EP0 Again After A Stall Ends With The Next Setup
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # A firmware EP0 stall ends with the next SETUP token (the
    # rule the model's Ep0Status comment records from silicon):
    # the halt flags clear when a new setup packet is handled,
    # and the new transfer is served. Before this clearing
    # existed, fix-plan MOD-5's data-path gating made any EP0
    # stall permanent - the gate's firmware stalls SET_INTERFACE
    # during enumeration, and the report-descriptor fetch that
    # followed was refused as "halted" on every arm (fix-plan
    # LB-2, second defect; gate log 2026-12-08: the firmware
    # armed EP0 for GET_DESCRIPTOR (report) and the model logged
    # "IN transfer started on halted endpoint 0"). Since the
    # SF fix run (2026-12-19, SF-8) the halt flags also clear
    # before the MOD-2b data-stage gate within the same call,
    # so a data stage arriving WITH the setup packet is served
    # too (pinned by "Should Serve A SETUP Data Stage That Ends
    # An EP0 Stall" above); the end-of-handling clearing stands
    # for every other path through this method.
    Execute Command             usbd WriteDoubleWord 0x500 0x1
    Execute Command             include @tests/peripherals/NRF52840_USBD.py
    Execute Command             usbd_host_setup_only 0x40 0x42 0x0
    Execute Command             usbd WriteDoubleWord 0x054 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x420
    Should Be Equal As Numbers  ${x}   0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x444
    Should Be Equal As Numbers  ${x}   0x1

    # The next SETUP ends the stall: HALTED reads clear, and an
    # EP0 IN transfer belonging to the new control transfer
    # completes and delivers.
    Execute Command             usbd_fill_ram 0x20003000 8 0xA5
    Execute Command             usbd_fill_ram 0x20005000 256 0x0
    Execute Command             usbd_host_setup_read_begin 0xC0 0x42 8
    ${x}=  Execute Command      usbd ReadDoubleWord 0x420
    Should Be Equal As Numbers  ${x}   0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x444
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x600 0x20003000
    Execute Command             usbd WriteDoubleWord 0x604 0x8
    Execute Command             usbd WriteDoubleWord 0x004 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x608
    Should Be Equal As Numbers  ${x}   0x8
    Execute Command             usbd_host_setup_read_flush 0x20005000
    ${x}=  Execute Command      sysbus ReadDoubleWord 0x20005100
    Should Be Equal As Numbers  ${x}   0x8
    ${x}=  Execute Command      sysbus ReadByte 0x20005007
    Should Be Equal As Numbers  ${x}   0xA5
