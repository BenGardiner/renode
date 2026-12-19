# USB enumeration test for the nRF52840 USBD model (USB.NRF_USBD):
# a Zephyr USB HID sample running on an nRF52840 DK enumerates on an
# emulated Linux host (HiFive Unleashed, Buildroot) over a
# USBConnector, in the two-machine pattern of tests/platforms/Fomu.robot.
# The host side asserts the enumeration the sample produces (sysfs
# identity, descriptor bytes, HID report descriptor); the device side
# asserts the post-enumeration USBD registers. The register-level
# semantics of the model are covered separately by
# tests/peripherals/NRF52840_USBD.robot.
#
# Every expected value below was derived from recorded two-machine
# runs of this exact setup against the sample (2026-12-04,
# work-plan item P1-4; run logs and the derivation table are in the
# project's verification record). No value is carried over from any
# other firmware.
#
# The device firmware is Zephyr's samples/subsys/usb/hid built for
# nrf52840dk_nrf52840 (upstream Zephyr v3.5.0 sample; build record
# kept with the staging of this test: sample size 1882760, SHA-1
# 29c7f9a1006e76f57fee88aba791a99fe319ef8d). The default URI below
# is the hosted-name form (size + SHA-1 suffix, verified on
# download) under which the maintainers are asked to host that
# build; until it is hosted, run locally with the staged sample:
#   renode-test --variable USBD_DEVICE_ELF:@/path/to/nrf52840dk-zephyr-usb-hid.elf \
#       tests/platforms/NRF52840_USBD_Enumeration.robot
# (Zephyr sets SCB->VTOR itself early in reset, so the ELF boots
# with a plain LoadELF, no boot stub.)
#
# Runtime (measured 2026-12-04/05, work-plan P6-4): about
# 50–60 s of test time on an unloaded host, roughly three
# quarters of it the emulated Linux host's boot; the
# enumeration itself takes ~3 s once the host is up. The cost
# is host-load-bound, not test-bound: under heavy host load a
# passing run took 691 s and one attempt starved in the boot
# phase (~590 s without reaching userspace). That profile is
# why this test is grouped under heavy_tests. Timeout posture
# (fix-plan ADJ-11): upstream's renode-test has no per-test
# timeout - tests.yaml carries no timeout field and the
# runner's --test-timeout defaults to unset - so this test
# carries none either; the only explicit retry budget in the
# file is the sysfs-appearance wait below (10 x 1 s).

*** Variables ***
${USBD_DEVICE_ELF}=           @https://dl.antmicro.com/projects/renode/nrf52840dk-zephyr-usb-hid.elf-s_1882760-29c7f9a1006e76f57fee88aba791a99fe319ef8d

# Expected descriptor bytes (derived 2026-12-04, see header).
# Device descriptor, 18 bytes: bcdUSB 2.00, class 0, EP0 max packet
# 64, VID 0x2fe3, PID 0x0006, bcdDevice 0x0305, strings 1/2/3,
# 1 configuration.
${EXPECTED_DEVICE_DESCRIPTOR}=  1201000200000040e32f0600050301020301
# Configuration descriptor hierarchy, 34 bytes: configuration
# (wTotalLength 34, 1 interface, value 1, attributes 0xe0,
# 100 mA) + interface 0 (1 endpoint, HID class, boot subclass,
# protocol 0) + HID descriptor (bcdHID 1.11, one 22-byte report
# descriptor) + endpoint 0x81 IN interrupt (max packet 16,
# interval 9). The descriptor walk sums to exactly 34.
${EXPECTED_CONFIG_DESCRIPTOR}=  09022200010100e03209040000010301000009211101000122160007058103100009
# HID report descriptor of the sample's single interface, 22 bytes;
# byte-identical to the sample source's hid_report_desc[].
${EXPECTED_REPORT_IF0}=  05010900a101150026ff0085017508950109008102c0

*** Keywords ***
Write To Uart And Wait
    [Arguments]            ${input}            ${expected_output}
    Write Line To Uart            ${input}
    Wait For Line On Uart         ${expected_output}

*** Test Cases ***
Should Enumerate Zephyr HID Sample On Linux Host
    # What this asserts (all values from the 2026-12-04 derivation
    # runs against the sample; three runs, identical results):
    #   - the kernel enumeration line, as printed on this route
    #     (see the speed caveat at the wait below);
    #   - sysfs identity: VID 0x2fe3, PID 0x0006, bcdDevice 0x0305,
    #     1 configuration, manufacturer "ZEPHYR", product
    #     "Zephyr HID sample". The serial string is deliberately
    #     NOT compared: it is hardware-derived (FICR) on silicon
    #     and synthetic under Renode (0000000000000000 in the
    #     derivation runs);
    #   - the device + configuration descriptor bytes, read back
    #     from the host as one hex line via the sysfs `descriptors`
    #     file (18 + 34 bytes);
    #   - the HID report descriptor, via the sysfs
    #     `report_descriptor` file under 1-1:1.0 (the sample
    #     presents a single interface, so there is no second
    #     report descriptor to assert);
    #   - post-enumeration registers on the device side, as read
    #     in the derivation runs (twice, settled, identical):
    #     EPINEN 3 (EP0 + EP1 IN: the sample's interrupt endpoint),
    #     EPOUTEN 1 (EP0), USBADDR 2 (the Linux host's assignment),
    #     INTEN 0x1e0140f (the mask Zephyr's USB stack leaves).

    Execute Command               using sysbus

    # Create an USB connector
    Execute Command               emulation CreateUSBConnector "usb_connector"

    # Create the nRF52840 DK board (USB device), running the sample
    Execute Command               mach create "nrf52840"
    Execute Command               machine LoadPlatformDescription @platforms/boards/nrf52840dk_nrf52840.repl
    Execute Command               sysbus LoadELF ${USBD_DEVICE_ELF}
    Execute Command               connector Connect usbd usb_connector

    # Create Linux board (USB host)
    Execute Command               mach clear
    Execute Command               set fdt @https://dl.antmicro.com/projects/renode/hifive_unleashed_usb--devicetree_with_pse_usb.dtb-s_8894-5e4fb8fcdadcd8e35c841a430a83bf66df192c69
    Execute Command               set bin @https://dl.antmicro.com/projects/renode/hifive_unleashed_usb--bbl.elf-s_17285160-88e89cf2bb6dc92d176cfffcabb06b0d8b28c1cc
    Execute Command               include @scripts/single-node/hifive_unleashed.resc
    Execute Command               machine LoadPlatformDescriptionFromString 'usb: USB.MPFS_USB @ sysbus 0x30020000 { MainIRQ -> plic@0x20 }'

    Create Terminal Tester
    ...                           sysbus.uart0
    ...                           machine=hifive-unleashed

    Execute Command               emulation SetGlobalQuantum "0.00001"

    Start Emulation

    Wait For Prompt On Uart       buildroot login:
    Write Line To Uart            root

    Wait For Prompt On Uart       Password:
    Write Line To Uart            root             waitForEcho=False

    Wait For Prompt On Uart       \#

    Execute Command               usb_connector RegisterInController usb
    # The enumeration line is matched by pattern (fix-plan
    # TST-7), not as an exact line. What the pattern pins is the
    # enumeration event itself on this route - a new device on
    # bus 1-1 via the musb-hdrc host controller. The speed word
    # and the device number are wild-carded: both are the host
    # side's, not the device's. The "high-speed" wording the
    # kernel prints here comes from the MPFS_USB host model,
    # which hardwires its POWER register's HS-mode flag to true;
    # neither the USB connector nor the device core carries a
    # device speed (adjudicated 2026-12-03, work-plan P2-7; the
    # nRF52840 is full-speed-only silicon) - so the word is not
    # asserted, in either direction. The device number is
    # assigned by the host in enumeration order.
    #
    # What stays exact, and route-shaped (work-plan P6-4): the
    # sysfs paths used below (1-1, 1-1:1.0) encode this
    # two-machine route's bus/port topology. If the host route,
    # its kernel, or its device set changes, expect to re-derive
    # the paths, and do not read a mismatch there as a device
    # model regression by default.
    Wait For Line On Uart         usb 1-1: new.* USB device number.* using musb-hdrc  treatAsRegex=true
    Write Line To Uart            cd /sys/bus/usb/devices

    # It might take a while for the USB device to show up.
    # Retry reviewed under work-plan P6-4: the held patch's
    # original form retried with a zero interval (10x, 0), which
    # busy-polls the emulated UART with back-to-back `ls`
    # commands; a 1 s pause keeps the same ten attempts without
    # hammering the shell.
    Wait Until Keyword Succeeds   10x    1s
    ...  Write To Uart And Wait   ls -l
    ...                           1-1

    Write Line To Uart            cd 1-1

    # identity fields (derivation item d)
    Write Line To Uart            cat idVendor
    Wait For Line On Uart         2fe3
    Write Line To Uart            cat idProduct
    Wait For Line On Uart         0006
    Write Line To Uart            cat bcdDevice
    Wait For Line On Uart         0305
    Write Line To Uart            cat bConfigurationValue
    Wait For Line On Uart         1
    Write Line To Uart            cat manufacturer
    Wait For Line On Uart         ZEPHYR
    Write Line To Uart            cat product
    Wait For Line On Uart         Zephyr HID sample

    # full descriptor bytes: one hex line, 18 + 34 bytes (the
    # trailing `echo` terminates the line: hexdump emits no
    # newline, and an unterminated line never matches)
    Write Line To Uart            hexdump -v -e '1/1 "%02x"' descriptors; echo
    Wait For Line On Uart         ${EXPECTED_DEVICE_DESCRIPTOR}${EXPECTED_CONFIG_DESCRIPTOR}

    # HID report descriptor: the sample's only interface is 1.0
    Write Line To Uart            hexdump -v -e '1/1 "%02x"' 1-1:1.0/*/report_descriptor; echo
    Wait For Line On Uart         ${EXPECTED_REPORT_IF0}

    # post-enumeration registers on the device side (derivation
    # item e; read settled in the derivation runs)
    Execute Command               mach set "nrf52840"
    ${epinen}=  Execute Command   usbd ReadDoubleWord 0x510
    Should Be Equal As Numbers    ${epinen}   0x3
    ${epouten}=  Execute Command  usbd ReadDoubleWord 0x514
    Should Be Equal As Numbers    ${epouten}   0x1
    ${usbaddr}=  Execute Command  usbd ReadDoubleWord 0x470
    Should Be Equal As Numbers    ${usbaddr}   0x2
    ${inten}=  Execute Command    usbd ReadDoubleWord 0x300
    Should Be Equal As Numbers    ${inten}   0x1e0140f
