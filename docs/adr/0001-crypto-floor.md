---
status: accepted
---

# macTAK's crypto floor: stronger than 5.5's defaults, still interoperable

On 2026-12-03 the owner decided that macTAK raises its **crypto floor** above
the defaults it inherited from ATAK 5.5's commo, without losing
interoperability with ATAK 5.5 devices or current TAK servers. This is a
deliberate exception to following 5.5 exactly. It follows the same reasoning
as verifying remote-import certificates instead of copying 5.5's accept-all.

The trigger was Anthropic's theoretical lattice-cryptography results
(2026-11-30) and NIST IR 8547 (final, 2026-10-27). NIST deprecates RSA, ECDSA
and ECDH after 2030 and disallows them after 2035. The lattice results don't
threaten deployed ML-KEM or ML-DSA, but they lower long-term confidence in
structured lattices. The advice is to stay with hybrid, swappable deployments
at the strongest parameter sets. macTAK's real exposure today is older.
Over TLS 1.2, 5.5's commo still allows static-RSA key exchange (no forward
secrecy) and CBC-SHA1 suites: the streaming connection to a server takes
OpenSSL's `DEFAULT` list, and that server's mission-package transfers take
`DEFAULT:!ECDH`, which also removes ECDHE. PKCS#12 files are written with
3DES, RC2-40 and a SHA-1 MAC.

The rule is **accept old, send new**. Where the two ends negotiate, as TLS
does, macTAK offers the strongest option and still accepts what 5.5 and
current servers speak. Where nothing is negotiated, macTAK reads the old
format and writes the new one, or keeps 5.5's format unchanged.

## Tier A: enforced now

Every TLS context commo makes gets one shared floor: streaming, QUIC, the
HTTPS proxy, and curl's mission-package, file and URL requests.

1. **TLS 1.2 minimum**, set explicitly. OpenSSL 3.5 already refuses TLS 1.1,
   so this changes nothing on the wire. It makes the floor a tested rule
   instead of a library default.
2. **TLS 1.2 suites are forward-secret AEAD only**: ECDHE or DHE with AES-GCM
   or ChaCha20-Poly1305, on the streaming connection and on mission-package
   transfers alike. 5.5's `DEFAULT` and `DEFAULT:!ECDH` lists are gone. A server that only
   speaks old TLS 1.2 can be reached through that server's **legacy TLS
   compatibility** switch. It is off by default, set per server, logged when
   used, and shown in the server's details. Servers saved before the switch
   existed load with it on (owner, 2026-12-05), so nothing already set up
   stops connecting. New servers start with it off.
3. **TLS 1.3 groups are pinned**: X25519MLKEM768 first, then X25519 and
   P-256, with SecP384r1MLKEM1024 supported but not sent as a key share.
   Peers without ML-KEM, such as ATAK 5.5 (quictls, OpenSSL 3.0) and
   Java-based TAK Servers, negotiate X25519 as they do today.
4. **PKCS#12 files are written with AES-256-CBC, PBKDF2 and a SHA-256 MAC.**
   Legacy files (3DES, RC2-40, SHA-1 MAC) are still read, so every existing
   TAK data package and Keychain export imports, and reading one is reported.
5. **OpenSSL 3.5 LTS security releases are adopted promptly** through the
   Homebrew pin process, without waiting for a milestone. The same goes for
   curl and ngtcp2, which carry TLS for commo's HTTPS and QUIC. The
   procedure is CONTRIBUTING's "Security releases: the fast path"; the
   fetch scripts fail the comms build when Homebrew's release moves past
   their pin, as the Brewfile's pins already did for openssl@3 (#318).

The work is tracked in #314, with PRs a–d in #315–#318 and the exit in #319.
Each item lands as a commo patch with a canary that fails before the change.
Before any item is enforced, it must pass a compatibility matrix in VMPal:
OpenTAKServer over TLS 1.2 and TLS 1.3, the ATAK 5.5 emulator over the mesh
and a shared server, legacy `.p12` import, and an old TLS-1.2-only server,
which must be refused unless its switch is on.

## Not changed

- **Mesh encryption** keeps 5.5's wire format exactly: AES-256-CBC with
  HMAC-SHA256 and its 64-character key (#310). The mesh has no negotiation,
  so any change would cut macTAK off from ATAK. It is symmetric, so the
  quantum concerns don't apply to it.
- **Post-quantum signatures** (ML-DSA or composite certificates) wait until
  TAK Server and ATAK can issue and verify them. ATAK 5.5 can't verify
  ML-DSA, so leading would break interoperability. Code should keep the
  algorithm swappable so the change is small when it comes.
- **Tier B** (an explicit OpenSSL security level 2, and warnings for server
  keys below RSA-3072) is proposed but not yet decided. Refusing RSA-2048
  would break TAK Server's default certificates.

## Considered options

- **Copying 5.5 exactly.** Rejected for TLS 1.2 suites and PKCS#12 writes:
  static RSA key exchange and 40-bit RC2 are weak today, regardless of
  quantum computers.
- **Enforcing the new suites with no escape hatch.** Rejected: a TLS-1.2-only
  server with old suites would become unreachable while operators update
  their stacks.
- **Moving the mesh to an AEAD format.** Rejected until ATAK moves, because
  it would break the mesh with every ATAK device.
