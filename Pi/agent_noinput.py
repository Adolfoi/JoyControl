#!/usr/bin/env python3
import dbus
import dbus.service
import dbus.mainloop.glib
import os
from gi.repository import GLib

AGENT_PATH = "/joycontrol/agent"
AGENT_CAPABILITY = os.environ.get("AGENT_CAPABILITY", "DisplayYesNo")

class Agent(dbus.service.Object):
    @dbus.service.method("org.bluez.Agent1", in_signature="", out_signature="")
    def Release(self):
        print("Agent.Release", flush=True)

    @dbus.service.method("org.bluez.Agent1", in_signature="o", out_signature="s")
    def RequestPinCode(self, device):
        print(f"Agent.RequestPinCode device={device}", flush=True)
        return "0000"

    @dbus.service.method("org.bluez.Agent1", in_signature="o", out_signature="u")
    def RequestPasskey(self, device):
        print(f"Agent.RequestPasskey device={device}", flush=True)
        return dbus.UInt32(0)

    @dbus.service.method("org.bluez.Agent1", in_signature="ouq", out_signature="")
    def DisplayPasskey(self, device, passkey, entered):
        print(f"Agent.DisplayPasskey device={device} passkey={passkey} entered={entered}", flush=True)

    @dbus.service.method("org.bluez.Agent1", in_signature="os", out_signature="")
    def DisplayPinCode(self, device, pincode):
        print(f"Agent.DisplayPinCode device={device} pincode={pincode}", flush=True)

    @dbus.service.method("org.bluez.Agent1", in_signature="ou", out_signature="")
    def RequestConfirmation(self, device, passkey):
        print(f"Agent.RequestConfirmation device={device} passkey={passkey} -> accept", flush=True)
        return

    @dbus.service.method("org.bluez.Agent1", in_signature="o", out_signature="")
    def RequestAuthorization(self, device):
        print(f"Agent.RequestAuthorization device={device} -> accept", flush=True)
        return

    @dbus.service.method("org.bluez.Agent1", in_signature="os", out_signature="")
    def AuthorizeService(self, device, uuid):
        print(f"Agent.AuthorizeService device={device} uuid={uuid} -> accept", flush=True)
        return

    @dbus.service.method("org.bluez.Agent1", in_signature="", out_signature="")
    def Cancel(self):
        print("Agent.Cancel", flush=True)

def main():
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SystemBus()
    Agent(bus, AGENT_PATH)
    mgr = dbus.Interface(bus.get_object("org.bluez", "/org/bluez"), "org.bluez.AgentManager1")
    mgr.RegisterAgent(AGENT_PATH, AGENT_CAPABILITY)
    mgr.RequestDefaultAgent(AGENT_PATH)
    print(f"Agent ready ({AGENT_CAPABILITY})", flush=True)
    GLib.MainLoop().run()

if __name__ == "__main__":
    main()
