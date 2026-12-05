# Register-level tests for the nRF52840 USBD peripheral (USB.NRF_USBD).
#
# Every expectation below is grounded in the nRF52840 Product
# Specification (USBD chapter: register table and bit fields) and the
# Nordic CMSIS-SVD for the nRF52840 (USBD peripheral; bit positions as
# in nrf52840_bitfields.h). Two conclusions shape the cases:
#   - AMOUNT (in EPIN[n]/EPOUT[n]) is read-only in the SVD; the model
#     sets it when a transfer completes. The EasyDMA case therefore
#     drives a transfer and then reads AMOUNT, and asserts that a bus
#     write to AMOUNT is ignored.
#   - The SETUP registers and USBADDR are read-only in the SVD, so
#     SET_ADDRESS cannot be exercised from the monitor and is not
#     covered by this suite; it is exercised end-to-end by real
#     enumeration in the local firmware-in-the-loop gate, where a
#     host's SET_ADDRESS lands in USBADDR.
#
# Structure imitates tests/peripherals/NRF52840_GPIO.robot: no Settings
# section, one *** Test Cases *** section, register access through
# `Execute Command <periph> ReadDoubleWord/WriteDoubleWord <hex>`.
#
# FRAMECNTR (0x520) is deliberately NOT asserted anywhere in this
# file: it is read-only on silicon (a SOF frame counter), while the
# model holds it as plain storage because no start-of-frame reaches
# it. A storage assertion here would pin the shell behaviour as if
# it were correct (work-plan P6-5).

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
    # pinned here). EPINEN gates the data path, so all endpoints
    # are enabled first, as the firmware does before use.
    Execute Command             usbd WriteDoubleWord 0x510 0xFF

    # EPIN0 triple (PTR 0x600 / MAXCNT 0x604 / AMOUNT 0x608)
    Execute Command             usbd WriteDoubleWord 0x600 0x20001000
    Execute Command             usbd WriteDoubleWord 0x604 0x04
    ${x}=  Execute Command      usbd ReadDoubleWord 0x600
    Should Be Equal As Numbers  ${x}   0x20001000
    ${x}=  Execute Command      usbd ReadDoubleWord 0x604
    Should Be Equal As Numbers  ${x}   0x04
    Execute Command             usbd WriteDoubleWord 0x608 0x04
    ${x}=  Execute Command      usbd ReadDoubleWord 0x608
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x004 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x608
    Should Be Equal As Numbers  ${x}   0x04

    # EPIN1 triple (PTR 0x614 / MAXCNT 0x618 / AMOUNT 0x61C)
    Execute Command             usbd WriteDoubleWord 0x614 0x20001800
    Execute Command             usbd WriteDoubleWord 0x618 0x08
    ${x}=  Execute Command      usbd ReadDoubleWord 0x614
    Should Be Equal As Numbers  ${x}   0x20001800
    ${x}=  Execute Command      usbd ReadDoubleWord 0x618
    Should Be Equal As Numbers  ${x}   0x08
    Execute Command             usbd WriteDoubleWord 0x61C 0x08
    ${x}=  Execute Command      usbd ReadDoubleWord 0x61C
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x008 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x61C
    Should Be Equal As Numbers  ${x}   0x08

    # EPIN2 triple (PTR 0x628 / MAXCNT 0x62C / AMOUNT 0x630)
    Execute Command             usbd WriteDoubleWord 0x628 0x20002000
    Execute Command             usbd WriteDoubleWord 0x62C 0x0C
    ${x}=  Execute Command      usbd ReadDoubleWord 0x628
    Should Be Equal As Numbers  ${x}   0x20002000
    ${x}=  Execute Command      usbd ReadDoubleWord 0x62C
    Should Be Equal As Numbers  ${x}   0x0C
    Execute Command             usbd WriteDoubleWord 0x630 0x0C
    ${x}=  Execute Command      usbd ReadDoubleWord 0x630
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x00C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x630
    Should Be Equal As Numbers  ${x}   0x0C

    # EPIN3 triple (PTR 0x63C / MAXCNT 0x640 / AMOUNT 0x644)
    Execute Command             usbd WriteDoubleWord 0x63C 0x20002800
    Execute Command             usbd WriteDoubleWord 0x640 0x10
    ${x}=  Execute Command      usbd ReadDoubleWord 0x63C
    Should Be Equal As Numbers  ${x}   0x20002800
    ${x}=  Execute Command      usbd ReadDoubleWord 0x640
    Should Be Equal As Numbers  ${x}   0x10
    Execute Command             usbd WriteDoubleWord 0x644 0x10
    ${x}=  Execute Command      usbd ReadDoubleWord 0x644
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x010 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x644
    Should Be Equal As Numbers  ${x}   0x10

    # EPIN4 triple (PTR 0x650 / MAXCNT 0x654 / AMOUNT 0x658)
    Execute Command             usbd WriteDoubleWord 0x650 0x20003000
    Execute Command             usbd WriteDoubleWord 0x654 0x14
    ${x}=  Execute Command      usbd ReadDoubleWord 0x650
    Should Be Equal As Numbers  ${x}   0x20003000
    ${x}=  Execute Command      usbd ReadDoubleWord 0x654
    Should Be Equal As Numbers  ${x}   0x14
    Execute Command             usbd WriteDoubleWord 0x658 0x14
    ${x}=  Execute Command      usbd ReadDoubleWord 0x658
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x014 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x658
    Should Be Equal As Numbers  ${x}   0x14

    # EPIN5 triple (PTR 0x664 / MAXCNT 0x668 / AMOUNT 0x66C)
    Execute Command             usbd WriteDoubleWord 0x664 0x20003800
    Execute Command             usbd WriteDoubleWord 0x668 0x18
    ${x}=  Execute Command      usbd ReadDoubleWord 0x664
    Should Be Equal As Numbers  ${x}   0x20003800
    ${x}=  Execute Command      usbd ReadDoubleWord 0x668
    Should Be Equal As Numbers  ${x}   0x18
    Execute Command             usbd WriteDoubleWord 0x66C 0x18
    ${x}=  Execute Command      usbd ReadDoubleWord 0x66C
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x018 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x66C
    Should Be Equal As Numbers  ${x}   0x18

    # EPIN6 triple (PTR 0x678 / MAXCNT 0x67C / AMOUNT 0x680)
    Execute Command             usbd WriteDoubleWord 0x678 0x20004000
    Execute Command             usbd WriteDoubleWord 0x67C 0x1C
    ${x}=  Execute Command      usbd ReadDoubleWord 0x678
    Should Be Equal As Numbers  ${x}   0x20004000
    ${x}=  Execute Command      usbd ReadDoubleWord 0x67C
    Should Be Equal As Numbers  ${x}   0x1C
    Execute Command             usbd WriteDoubleWord 0x680 0x1C
    ${x}=  Execute Command      usbd ReadDoubleWord 0x680
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x01C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x680
    Should Be Equal As Numbers  ${x}   0x1C

    # EPIN7 triple (PTR 0x68C / MAXCNT 0x690 / AMOUNT 0x694)
    Execute Command             usbd WriteDoubleWord 0x68C 0x20004800
    Execute Command             usbd WriteDoubleWord 0x690 0x20
    ${x}=  Execute Command      usbd ReadDoubleWord 0x68C
    Should Be Equal As Numbers  ${x}   0x20004800
    ${x}=  Execute Command      usbd ReadDoubleWord 0x690
    Should Be Equal As Numbers  ${x}   0x20
    Execute Command             usbd WriteDoubleWord 0x694 0x20
    ${x}=  Execute Command      usbd ReadDoubleWord 0x694
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x020 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x694
    Should Be Equal As Numbers  ${x}   0x20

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

    # EPOUT0 triple (PTR 0x700 / MAXCNT 0x704 / AMOUNT 0x708)
    Execute Command             usbd WriteDoubleWord 0x700 0x20011000
    Execute Command             usbd WriteDoubleWord 0x704 0x08
    ${x}=  Execute Command      usbd ReadDoubleWord 0x700
    Should Be Equal As Numbers  ${x}   0x20011000
    ${x}=  Execute Command      usbd ReadDoubleWord 0x704
    Should Be Equal As Numbers  ${x}   0x08
    Execute Command             usbd WriteDoubleWord 0x708 0x08
    ${x}=  Execute Command      usbd ReadDoubleWord 0x708
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x028 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x708
    Should Be Equal As Numbers  ${x}   0x0

    # EPOUT1 triple (PTR 0x714 / MAXCNT 0x718 / AMOUNT 0x71C)
    Execute Command             usbd WriteDoubleWord 0x714 0x20011800
    Execute Command             usbd WriteDoubleWord 0x718 0x10
    ${x}=  Execute Command      usbd ReadDoubleWord 0x714
    Should Be Equal As Numbers  ${x}   0x20011800
    ${x}=  Execute Command      usbd ReadDoubleWord 0x718
    Should Be Equal As Numbers  ${x}   0x10
    Execute Command             usbd WriteDoubleWord 0x71C 0x10
    ${x}=  Execute Command      usbd ReadDoubleWord 0x71C
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x02C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x71C
    Should Be Equal As Numbers  ${x}   0x0

    # EPOUT2 triple (PTR 0x728 / MAXCNT 0x72C / AMOUNT 0x730)
    Execute Command             usbd WriteDoubleWord 0x728 0x20012000
    Execute Command             usbd WriteDoubleWord 0x72C 0x18
    ${x}=  Execute Command      usbd ReadDoubleWord 0x728
    Should Be Equal As Numbers  ${x}   0x20012000
    ${x}=  Execute Command      usbd ReadDoubleWord 0x72C
    Should Be Equal As Numbers  ${x}   0x18
    Execute Command             usbd WriteDoubleWord 0x730 0x18
    ${x}=  Execute Command      usbd ReadDoubleWord 0x730
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x030 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x730
    Should Be Equal As Numbers  ${x}   0x0

    # EPOUT3 triple (PTR 0x73C / MAXCNT 0x740 / AMOUNT 0x744)
    Execute Command             usbd WriteDoubleWord 0x73C 0x20012800
    Execute Command             usbd WriteDoubleWord 0x740 0x20
    ${x}=  Execute Command      usbd ReadDoubleWord 0x73C
    Should Be Equal As Numbers  ${x}   0x20012800
    ${x}=  Execute Command      usbd ReadDoubleWord 0x740
    Should Be Equal As Numbers  ${x}   0x20
    Execute Command             usbd WriteDoubleWord 0x744 0x20
    ${x}=  Execute Command      usbd ReadDoubleWord 0x744
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x034 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x744
    Should Be Equal As Numbers  ${x}   0x0

    # EPOUT4 triple (PTR 0x750 / MAXCNT 0x754 / AMOUNT 0x758)
    Execute Command             usbd WriteDoubleWord 0x750 0x20013000
    Execute Command             usbd WriteDoubleWord 0x754 0x28
    ${x}=  Execute Command      usbd ReadDoubleWord 0x750
    Should Be Equal As Numbers  ${x}   0x20013000
    ${x}=  Execute Command      usbd ReadDoubleWord 0x754
    Should Be Equal As Numbers  ${x}   0x28
    Execute Command             usbd WriteDoubleWord 0x758 0x28
    ${x}=  Execute Command      usbd ReadDoubleWord 0x758
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x038 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x758
    Should Be Equal As Numbers  ${x}   0x0

    # EPOUT5 triple (PTR 0x764 / MAXCNT 0x768 / AMOUNT 0x76C)
    Execute Command             usbd WriteDoubleWord 0x764 0x20013800
    Execute Command             usbd WriteDoubleWord 0x768 0x30
    ${x}=  Execute Command      usbd ReadDoubleWord 0x764
    Should Be Equal As Numbers  ${x}   0x20013800
    ${x}=  Execute Command      usbd ReadDoubleWord 0x768
    Should Be Equal As Numbers  ${x}   0x30
    Execute Command             usbd WriteDoubleWord 0x76C 0x30
    ${x}=  Execute Command      usbd ReadDoubleWord 0x76C
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x03C 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x76C
    Should Be Equal As Numbers  ${x}   0x0

    # EPOUT6 triple (PTR 0x778 / MAXCNT 0x77C / AMOUNT 0x780)
    Execute Command             usbd WriteDoubleWord 0x778 0x20014000
    Execute Command             usbd WriteDoubleWord 0x77C 0x38
    ${x}=  Execute Command      usbd ReadDoubleWord 0x778
    Should Be Equal As Numbers  ${x}   0x20014000
    ${x}=  Execute Command      usbd ReadDoubleWord 0x77C
    Should Be Equal As Numbers  ${x}   0x38
    Execute Command             usbd WriteDoubleWord 0x780 0x38
    ${x}=  Execute Command      usbd ReadDoubleWord 0x780
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x040 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x780
    Should Be Equal As Numbers  ${x}   0x0

    # EPOUT7 triple (PTR 0x78C / MAXCNT 0x790 / AMOUNT 0x794)
    Execute Command             usbd WriteDoubleWord 0x78C 0x20014800
    Execute Command             usbd WriteDoubleWord 0x790 0x40
    ${x}=  Execute Command      usbd ReadDoubleWord 0x78C
    Should Be Equal As Numbers  ${x}   0x20014800
    ${x}=  Execute Command      usbd ReadDoubleWord 0x790
    Should Be Equal As Numbers  ${x}   0x40
    Execute Command             usbd WriteDoubleWord 0x794 0x40
    ${x}=  Execute Command      usbd ReadDoubleWord 0x794
    Should Be Equal As Numbers  ${x}   0x0
    Execute Command             usbd WriteDoubleWord 0x044 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x794
    Should Be Equal As Numbers  ${x}   0x0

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
    # bit 1 on completion.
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
    # EPSTATUS 0, USBADDR 0, EPIN1 AMOUNT 0, and the SETUP
    # registers read the all-zero packet.
    ${x}=  Execute Command      usbd ReadDoubleWord 0x300
    Should Be Equal As Numbers  ${x}   0x0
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

    # Enable EPIN1 (EPINEN at 0x510) and drive the same transfer:
    # now it completes - AMOUNT reads the transferred count and
    # EPDATASTATUS bit 1 is set by the model.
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
    # its start and ENDEPIN1 (0x10C) on completion.
    Execute Command             usbd WriteDoubleWord 0x510 0x2
    Execute Command             usbd WriteDoubleWord 0x614 0x20002000
    Execute Command             usbd WriteDoubleWord 0x618 0x08
    Execute Command             usbd WriteDoubleWord 0x008 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x104
    Should Be Equal As Numbers  ${x}   0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x10C
    Should Be Equal As Numbers  ${x}   0x1

Should Reflect EP0 Stall State In HALTED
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
    # directions report halted. TASKS_EP0STATUS (0x050) is the
    # documented resume and clears the halt state.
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
    # core at all today).
    Execute Command             usbd WriteDoubleWord 0x100 0x1
    ${x}=  Execute Command      usbd ReadDoubleWord 0x100
    Should Be Equal As Numbers  ${x}   0x1
    Execute Command             usbd WriteDoubleWord 0x100 0x0
    ${x}=  Execute Command      usbd ReadDoubleWord 0x100
    Should Be Equal As Numbers  ${x}   0x0

Should Read SETUP Registers As Zero On A Fresh Machine
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # The eight SETUP registers (0x480-0x49C in the product
    # specification) are read-only views of the last setup packet.
    # Before the first setup packet arrives they must read as the
    # all-zero packet - and reading them must not fault the
    # peripheral. (Work-plan P2-5: this case is the standing guard
    # for the fresh-machine SETUP read.)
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
    Execute Command             usbd WriteDoubleWord 0x510 0x8
    Execute Command             usbd WriteDoubleWord 0x650 0x20002000
    Execute Command             usbd WriteDoubleWord 0x654 0x08
    Execute Command             usbd WriteDoubleWord 0x010 0x1
    Execute Command             usbd WriteDoubleWord 0x50C 0x83
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x283

    # The documented stall recovery forces DATA0 back (VALUE=1,
    # 0x183), and the register reads the forced state.
    Execute Command             usbd WriteDoubleWord 0x50C 0x183
    ${x}=  Execute Command      usbd ReadDoubleWord 0x50C
    Should Be Equal As Numbers  ${x}   0x183

Should Apply Datasheet Consequences On Bus Reset
    Execute Command             emulation Mode SynchronizedTimers
    Execute Command             include @scripts/single-node/nrf52840.resc

    # Dirty the model into a configured, mid-session state: an
    # INTEN mask, several endpoints enabled, an EPIN1 transfer
    # (EPDATASTATUS/EPSTATUS set, AMOUNT standing), a stall on
    # EPOUT0, and a forced DATA1 toggle on EP2 OUT.
    Execute Command             usbd WriteDoubleWord 0x300 0x1c01407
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
    # pins every consequence the datasheet prescribes.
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
    # the event drops it.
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

Should Reflect Per-Endpoint Stall State In HALTED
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
