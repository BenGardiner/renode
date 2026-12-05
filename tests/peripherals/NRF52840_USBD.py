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
# a failure, not a partial pass.

from System import Array, Byte


def _usbd_peripheral(bus):
    # The USBD peripheral is registered under the name "usbd" at its
    # datasheet address 0x40027000; match either so the helper does
    # not depend on the machine's naming.
    for cand in bus.GetRegisteredPeripherals():
        name = str(cand)
        if ".usbd " in name or "0x40027000" in name:
            return cand.Peripheral
    return None


def mc_usbd_host_write(endpoint, byte_count, payload_value):
    bus = monitor.Machine.SystemBus
    peripheral = _usbd_peripheral(bus)
    if peripheral is None:
        raise Exception("usbd_host_write: USBD peripheral not found")
    value = int(payload_value)
    data = Array[Byte]([(value >> (8 * i)) & 0xFF
                        for i in range(int(byte_count))])
    pipe = peripheral.ConnectUSB().ConnectEndpointWrite(int(endpoint))
    if pipe is None:
        raise Exception("usbd_host_write: no write pipe for EP%s" % endpoint)
    pipe.Write(data)


def mc_usbd_host_read(endpoint, byte_count, capture_address):
    bus = monitor.Machine.SystemBus
    peripheral = _usbd_peripheral(bus)
    if peripheral is None:
        raise Exception("usbd_host_read: USBD peripheral not found")
    pipe = peripheral.ConnectUSB().ConnectEndpointRead(int(endpoint))
    if pipe is None:
        raise Exception("usbd_host_read: no read pipe for EP%s" % endpoint)
    received = []
    while len(received) < int(byte_count):
        ok, packet = pipe.TryRead()
        if not ok:
            raise Exception("usbd_host_read: only %d of %d bytes arrived on EP%s"
                            % (len(received), int(byte_count), endpoint))
        received.extend([int(b) for b in packet])
    bus.WriteBytes(Array[Byte](received[:int(byte_count)]),
                   int(capture_address))
