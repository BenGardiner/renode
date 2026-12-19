#
# Copyright (c) 2010-2026 Antmicro
#
# This file is licensed under the MIT License.
# Full license text is available in 'licenses/MIT.txt'.
#
# Monitor-Python host driver for the NRF52840 USBD register test
# (NRF52840_USBD.robot).
#
# The register suite runs a single machine with no USB host, so no
# host controller can deliver an OUT transfer to the device. This
# helper drives the model's own IUSBConnection - the same entry a
# USBConnector-attached host controller uses - so a test case can
# deliver an OUT transfer with known contents inside renode-test:
#
#     Execute Command    include @tests/peripherals/NRF52840_USBD.py
#     Execute Command    usbd_host_write    1    5    0x42EFBEADDE
#
# Arguments are the endpoint number, the byte count, and the
# payload as one integer in little-endian byte order (the example
# sends the five bytes DE AD BE EF 42). Integers only: the monitor
# command parser resolves bare word arguments as emulation element
# names, so a hex string argument never reaches the function.
#
# The write travels the genuine host path (USBDeviceCore pipe ->
# the model's host-write handler): SIZE.EPOUT[n] is filled on
# arrival, and the payload is delivered to RAM at EPOUT[n].PTR
# when the case arms TASKS_STARTEPOUT[n], exactly as with a real
# host. It is not a back door into the model's internals.
#
# The matching read side reads what the device sent, so a case can
# check the IN direction's contents too:
#
#     Execute Command    usbd_host_read    2    13    0x20006000
#
# Arguments are the endpoint number, the byte count, and the
# address of a capture buffer in RAM - the host application's
# receive buffer. The helper collects the packets the model's
# EasyDMA pushed through the same IUSBConnection (ConnectEndpointRead
# -> the endpoint's queued packets) and lands them in the capture
# buffer, where the case asserts them byte for byte. It raises if
# fewer bytes arrive than the case asked for: a short transfer is
# a failure, not a partial pass. It also raises if the device
# sends MORE bytes than requested (fix-plan TST-1): over-delivery
# is a failure too, not a pass with the tail silently truncated.
# (A zero-length packet queued behind an exact-multiple transfer
# is the core's transfer terminator, not surplus data, and does
# not trip the check.)
#
# Payloads wider than 8 bytes cannot be passed to
# usbd_host_write as one integer (the monitor parses command
# arguments as 64-bit values and the literal overflows before
# the driver runs). Multi-packet cases use the fill route:
#
#     Execute Command    usbd_host_write_fill    2    100    0x5A
#
# which writes 100 copies of one byte value. The payloads in
# those cases are flat patterns by design, spot-checked in RAM
# by the cases themselves.
#
# There is deliberately no host-side read for a zero-length IN
# transfer: the core's USBEndpoint.DeviceWrite discards empty
# writes (its chunking loop enqueues nothing for a zero-length
# input), so a device ZLP never reaches a host reader on this
# route. The suite's IN ZLP case therefore pins the model's
# completion semantics (AMOUNT, events, data toggle) and says
# so in its comment; the core behaviour is recorded in the
# project's verification record as a core limitation.
#
# Control transfers are delivered through the setup pipe:
#
#     Execute Command    usbd_host_setup_write    5    0x42EFBEADDE
#     Execute Command    usbd_host_setup_only    0x00    0x05    0x07
#
# usbd_host_setup_write sends a SETUP packet (vendor request
# 0x42, host-to-device, device recipient - a request no
# standard-request handling intercepts, so the data stage is the
# whole subject) followed by its OUT data stage, through
# ConnectEndpointSetup(0): the core's own USBPipeSetupEp0, the
# same entry a USBConnector host's control transfers traverse.
# usbd_host_setup_only sends a bare SETUP packet with no data
# stage; its arguments are bmRequestType, bRequest and wValue
# (the example is SET_ADDRESS, address 7). Two implementation
# notes, both forced by the monitor environment: IUSBPipeSetup's
# SetupWrite convenience method is an interface default method
# and is not callable from IronPython, so the helpers use the
# pipe's own two steps (SetupPacketWrite, then Write for the
# data stage); and the SetupPacket struct is built from its
# eight wire bytes via Packet.Decode, because IronPython cannot
# assign a value type's fields one by one reliably.
#
# Control reads use the same pipe in the other direction:
#
#     Execute Command    usbd_host_setup_read_begin    0xC0    0x42    100
#     Execute Command    usbd_host_setup_read_flush    0x20005000
#
# usbd_host_setup_read_begin sends a device-to-host SETUP packet
# through SetupPacketWrite, which is the pipe's own read route:
# the core hands the model a response callback that queues what
# the device sends into the pipe's read buffer. The case then
# arms EPIN0 packet by packet through the registers, as the
# firmware would. usbd_host_setup_read_flush drains whatever the
# device has delivered so far into a capture area in RAM (the
# delivered bytes at the given address, their count as a
# doubleword 0x100 bytes later), so a case can assert both that
# nothing is delivered before the data stage completes and that
# the completed stage arrives whole (fix-plan LB-2).

from System import Array, Byte
from Antmicro.Renode.Core.USB import SetupPacket
from Antmicro.Renode.Utilities.Packets import Packet


def _usbd_peripheral(bus):
    # The USBD peripheral is registered under the name "usbd" at
    # its datasheet address 0x40027000. Match either as a whole
    # registration token (fix-plan TST-8): the previous substring
    # match would also have accepted a name merely containing
    # "usbd" or the address digits. Fail loudly on absence and
    # on ambiguity instead of silently taking the first hit.
    matches = []
    for cand in bus.GetRegisteredPeripherals():
        tokens = []
        current = ""
        for ch in str(cand):
            if ch.isalnum():
                current += ch
            elif current:
                tokens.append(current)
                current = ""
        if current:
            tokens.append(current)
        if "usbd" in tokens or "0x40027000" in tokens:
            if all(cand.Peripheral is not other for other in matches):
                matches.append(cand.Peripheral)
    if len(matches) == 0:
        raise Exception("usbd driver: USBD peripheral not found "
                        "(no registration named 'usbd' at 0x40027000)")
    if len(matches) > 1:
        raise Exception("usbd driver: %d peripherals match the USBD "
                        "registration; refusing to guess" % len(matches))
    return matches[0]


def _payload(byte_count, payload_value):
    value = int(payload_value)
    return Array[Byte]([(value >> (8 * i)) & 0xFF
                        for i in range(int(byte_count))])


def mc_usbd_host_write(endpoint, byte_count, payload_value):
    bus = monitor.Machine.SystemBus
    peripheral = _usbd_peripheral(bus)
    pipe = peripheral.ConnectUSB().ConnectEndpointWrite(int(endpoint))
    if pipe is None:
        raise Exception("usbd_host_write: no write pipe for EP%s" % endpoint)
    pipe.Write(_payload(byte_count, payload_value))


def mc_usbd_host_read(endpoint, byte_count, capture_address):
    bus = monitor.Machine.SystemBus
    peripheral = _usbd_peripheral(bus)
    pipe = peripheral.ConnectUSB().ConnectEndpointRead(int(endpoint))
    if pipe is None:
        raise Exception("usbd_host_read: no read pipe for EP%s" % endpoint)
    wanted = int(byte_count)
    received = []
    while len(received) < wanted:
        ok, packet = pipe.TryRead()
        if not ok:
            raise Exception("usbd_host_read: only %d of %d bytes arrived on EP%s"
                            % (len(received), wanted, endpoint))
        received.extend([int(b) for b in packet])
    if len(received) > wanted:
        raise Exception("usbd_host_read: surplus data on EP%s - the device "
                        "sent %d bytes, more than the %d requested"
                        % (endpoint, len(received), wanted))
    # Nothing further may be queued except the core's zero-length
    # transfer terminator on exact-multiple transfers.
    ok, packet = pipe.TryRead()
    if ok and len(packet) != 0:
        raise Exception("usbd_host_read: surplus data on EP%s - a further "
                        "%d-byte packet is queued beyond the %d requested bytes"
                        % (endpoint, len(packet), wanted))
    bus.WriteBytes(Array[Byte](received), int(capture_address))


def mc_usbd_host_write_fill(endpoint, byte_count, byte_value):
    bus = monitor.Machine.SystemBus
    peripheral = _usbd_peripheral(bus)
    pipe = peripheral.ConnectUSB().ConnectEndpointWrite(int(endpoint))
    if pipe is None:
        raise Exception("usbd_host_write_fill: no write pipe for EP%s" % endpoint)
    count = int(byte_count)
    value = int(byte_value)
    if count < 0 or value < 0 or value > 0xFF:
        raise Exception("usbd_host_write_fill: bad count or byte value")
    pipe.Write(Array[Byte]([value] * count))


def _setup_pipe(peripheral):
    pipe = peripheral.ConnectUSB().ConnectEndpointSetup(0)
    if pipe is None:
        raise Exception("usbd driver: no setup pipe for EP0")
    return pipe


def _setup_packet(request_type, request, value, index, count):
    raw = Array[Byte]([int(request_type) & 0xFF, int(request) & 0xFF,
                       int(value) & 0xFF, (int(value) >> 8) & 0xFF,
                       int(index) & 0xFF, (int(index) >> 8) & 0xFF,
                       int(count) & 0xFF, (int(count) >> 8) & 0xFF])
    return Packet.Decode[SetupPacket](raw)


def mc_usbd_host_setup_write(byte_count, payload_value):
    bus = monitor.Machine.SystemBus
    peripheral = _usbd_peripheral(bus)
    count = int(byte_count)
    packet = _setup_packet(0x40, 0x42, 0, 0, count)
    pipe = _setup_pipe(peripheral)
    pipe.SetupPacketWrite(packet)
    pipe.Write(_payload(count, payload_value))


def mc_usbd_host_setup_only(request_type, request, value):
    bus = monitor.Machine.SystemBus
    peripheral = _usbd_peripheral(bus)
    packet = _setup_packet(request_type, request, value, 0, 0)
    pipe = _setup_pipe(peripheral)
    pipe.SetupPacketWrite(packet)


_setup_read_stash = []


def mc_usbd_host_setup_read_begin(request_type, request, count):
    bus = monitor.Machine.SystemBus
    peripheral = _usbd_peripheral(bus)
    del _setup_read_stash[:]
    packet = _setup_packet(request_type, request, 0, 0, count)
    pipe = _setup_pipe(peripheral)
    pipe.SetupPacketWrite(packet)


def mc_usbd_host_setup_read_flush(capture_address):
    bus = monitor.Machine.SystemBus
    peripheral = _usbd_peripheral(bus)
    pipe = _setup_pipe(peripheral)
    while True:
        ok, packet = pipe.TryRead()
        if not ok:
            break
        _setup_read_stash.extend([int(b) for b in packet])
    address = int(capture_address)
    if _setup_read_stash:
        bus.WriteBytes(Array[Byte](_setup_read_stash), address)
    bus.WriteDoubleWord(address + 0x100, len(_setup_read_stash))


def mc_usbd_fill_ram(address, byte_count, byte_value):
    bus = monitor.Machine.SystemBus
    count = int(byte_count)
    value = int(byte_value)
    if count < 0 or value < 0 or value > 0xFF:
        raise Exception("usbd_fill_ram: bad count or byte value")
    bus.WriteBytes(Array[Byte]([value] * count), int(address))
