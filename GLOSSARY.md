# macTAK

macTAK is a native macOS client for the TAK ecosystem, built to match ATAK 5.5
and to work with ATAK devices and TAK servers.

## Security

**Crypto floor**:
The weakest protocol versions, algorithms and formats macTAK will use or
accept. It is set by ADR 0001 and is stricter than ATAK 5.5's defaults where
that doesn't break interoperability.
_Avoid_: crypto profile, security baseline

**Legacy TLS compatibility**:
A per-server permission, off by default, to reach a server that only speaks
older TLS 1.2 cipher suites below the crypto floor.
_Avoid_: insecure mode, compatibility mode

**Mesh key**:
The shared secret that encrypts mesh traffic between macTAK and ATAK devices,
in ATAK 5.5's format.
_Avoid_: network key, encryption passphrase
