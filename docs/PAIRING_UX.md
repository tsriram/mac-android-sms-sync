# Pairing

The Mac shows a code and the phone scans it. Nobody picks a phone from a list, copies text between devices, or enters a PIN.

## What the user sees

1. Mac setup shows a QR code with the same 16 characters beneath it.
2. On the phone, SMS access comes first, then the camera opens. **Type the code instead** needs no camera.
3. Both screens move on by themselves. The Mac shows what is left to do; the phone asks about login codes (Android 17) and contact names.

If nothing happens after about 15 seconds, the phone shows its address, which can be entered under **Having trouble?** on the Mac.

## Protocol

The code is 16 characters from `0123456789ABCDEFGHJKMNPQRSTVWXYZ` (80 random bits). The QR text is `SMSYNC2:` plus the code. The code never travels over the network.

The Mac asks each phone it discovers, about every 1.2 seconds, whether it scanned the code. The connection is pinned to the fingerprint that phone advertises, which is not trusted yet.

- Request: `POST /api/pair` with the form body `nonce=<64 hex>&proof=<64 hex>`. The proof is HMAC-SHA256, keyed with the code, over `SMSync pairing 2`, `mac`, the certificate fingerprint, and the nonce, joined by newlines.
- Answer: 401 until the phone has this code. Then a credential, the phone's name, and a proof over `phone`, the fingerprint, the nonce, and the credential.

Both proofs include the certificate fingerprint, so neither can be relayed through another certificate. The Mac saves nothing unless the phone's proof is right.

| Limit | Value |
| --- | --- |
| Phone waits for the Mac after scanning | 3 minutes, in memory only |
| Mac shows one code | 10 minutes, then a new one; the last is still accepted long enough for a scan in progress |
| Macs admitted per scan | One. The same Mac may repeat its request to recover a lost answer. |

Wrong proofs are not counted: guessing 80 bits in three minutes is not practical, and a counter would let any device on the network block pairing. Closing the Mac window ends its code.

A saved pairing is kept until a new one succeeds. The implementation is `PairingOffer` in each app; both are tested against the same fixed values.

## Not verified yet

Scanning from a real screen with a physical phone, in different light, and with large text; two Macs showing codes at once; networks that keep devices apart.
