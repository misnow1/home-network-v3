# home-network-v3

The words that this repository uses for its home network, its lab and its automation.

## Language

### Environments

**Lab**:
The disposable virtual machines under `lab.test`, for development and integration tests.
_Avoid_: test env, staging

**Production**:
The real fleet of hosts that the household uses.
_Avoid_: live, prod (in prose)

**Hypervisor**:
A host that runs virtual machines. In **Production** these are the physical hosts kif and kvm01.
_Avoid_: KVM host

**Site**:
A physical location with its own subnet, as Active Directory models it.
_Avoid_: location

### Applying change

**Bootstrap**:
The one-time creation of something that does not exist yet, such as the Active Directory domain.

**Converge**:
To apply a playbook that brings a host to its declared state. You can safely repeat it.
_Avoid_: deploy, provision (for an existing host)

**Greenfield**:
A build that has no existing domain to join.

**Repave**:
To replace the operating system of a host with a fresh Ubuntu install, then **Converge** it.
_Avoid_: reimage, in-place migration

**Cutover**:
The moment when production traffic or authority moves from an old system to its replacement.

**Break-glass override**:
An explicit opt-in that lets a guarded playbook run against **Production**.
_Avoid_: bare "break-glass"

**Break-glass account**:
A local login that works when Active Directory does not.
_Avoid_: bare "break-glass", operator account

### Work and tests

**Slice**:
A numbered roadmap item that someone delivers and proves from end to end.
_Avoid_: phase, milestone

**Integration slice**:
The part of the **Lab** suite that one Tier 3 run covers. A **Slice** is a different thing.
_Avoid_: bare "slice"

**Tier 1, Tier 2, Tier 3**:
The three test levels: linters and syntax, structural tests, and integration tests on **Lab** machines.

### Edge

**Edge**:
The hosts that the Internet can reach: the **Reverse proxy** and the **Bastion**.

**Bastion**:
The host that accepts only SSH, as a jump point into the network.
_Avoid_: jump box

**Reverse proxy**:
The host that terminates public HTTPS and forwards requests to the applications behind it.
_Avoid_: ingress

**Proxy backend network**:
The isolated network that links the **Reverse proxy** to the applications behind it. It is not public.
_Avoid_: docker edge, edge VLAN

**Forward-auth**:
A check where the **Reverse proxy** asks Authelia to approve a request before it passes the request on.

**Observe mode**:
The web application firewall records its detections and does not block them. Known-bad and manual bans still apply.

**Enforce mode**:
The web application firewall blocks its detections.

### Identity and DNS

**Replica DC**:
A domain controller that joined an existing domain after its creation.
_Avoid_: secondary DC, backup DC

**Domain member**:
A host that is joined to Active Directory and is not a domain controller.

**LDAP VIP**:
The floating address for LDAP clients. One healthy domain controller holds it at a time.

**Lease-driven DDNS**:
A dynamic DNS update that a DHCP lease event starts. The client does not send the update itself.

**DDNS API**:
The service on a domain controller that accepts lease events and makes authenticated DNS updates for DHCP hosts.

**dnsmasq hook**:
The small handler on a DHCP server that forwards lease events to the **DDNS API**. It does not update DNS itself.

### Data

**Scope manifest**:
The declared list of what a backup includes.

**Restore drill**:
A rehearsed restore that proves you can use a backup.

**Consume owner mapping**:
The rule that sets the Paperless owner of a new file from the user folder that received it.
