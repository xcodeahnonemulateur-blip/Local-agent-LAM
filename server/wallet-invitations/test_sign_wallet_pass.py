import base64
import io
import json
from pathlib import Path
import tempfile
import unittest
from zipfile import ZipFile

import sign_wallet_pass as wallet


CLAIMS = {
    "kind": "paid",
    "status": "payment_verified",
    "event": "Rencontre LAM",
    "starts_at": "2027-01-19T20:00:00+01:00",
    "venue": "Paris",
    "serial": "serial_123456789",
    "qr_token": base64.urlsafe_b64encode(bytes(range(32))).decode().rstrip("="),
}
PASS_TYPE, TEAM, ISSUER = "pass.com.example.events", "ABCDEFGHIJ", "Organisateur Démo"


class WalletTests(unittest.TestCase):
    def make_doc(self, **fields):
        return wallet.pass_document(CLAIMS | fields, PASS_TYPE, TEAM, ISSUER)

    def test_event_and_opaque_qr(self):
        doc = self.make_doc()
        self.assertIn("eventTicket", doc)
        self.assertEqual(doc["barcodes"][0]["message"], CLAIMS["qr_token"])
        self.assertNotIn(CLAIMS["venue"], doc["barcodes"][0]["message"])
        self.assertTrue(doc["sharingProhibited"])

    def test_fail_closed_and_no_guest_data(self):
        for fields in ({"status": "pending"}, {"status": "registered"},
                       {"guest_name": "Personne"}, {"starts_at": "2027-01-19T20:00:00"},
                       {"qr_token": "https://example.test/attendees/123"},
                       {"event": "Titre\nInjecté"}, {"serial": CLAIMS["qr_token"]}):
            with self.subTest(fields=fields), self.assertRaises((ValueError, KeyError)):
                self.make_doc(**fields)
        self.assertIn("eventTicket", self.make_doc(kind="free", status="registered"))

    def test_archive_root_and_manifest(self):
        data = {"pass.json": wallet.json_bytes(self.make_doc()), "icon.png": b"test-icon"}
        manifest = wallet.hashed_manifest(data)
        with ZipFile(io.BytesIO(wallet.make_archive(data, manifest, b"test-signature"))) as archive:
            self.assertEqual(set(archive.namelist()), {"pass.json", "icon.png", "manifest.json", "signature"})
            self.assertEqual(archive.read("signature"), b"test-signature")
            self.assertEqual(set(json.loads(archive.read("manifest.json"))), set(data))
        with self.assertRaises(ValueError):
            wallet.hashed_manifest(data | {"../private-key.pem": b"excluded"})

    def test_certificate_identity_and_detached_signature(self):
        with tempfile.TemporaryDirectory() as base:
            folder = Path(base)
            ca, ca_key = folder / "test-ca.pem", folder / "test-ca-key.pem"
            csr, cert, key = folder / "test.csr", folder / "test-leaf.pem", folder / "test-leaf-key.pem"
            wallet.openssl("req", "-new", "-x509", "-nodes", "-newkey", "rsa:2048",
                           "-keyout", ca_key, "-out", ca, "-days", "1", "-subj", "/CN=Test CA",
                           "-addext", "basicConstraints=critical,CA:TRUE")
            wallet.openssl("req", "-new", "-nodes", "-newkey", "rsa:2048",
                           "-keyout", key, "-out", csr, "-subj", f"/CN=Test Wallet/UID={PASS_TYPE}/OU={TEAM}")
            wallet.openssl("x509", "-req", "-in", csr, "-CA", ca, "-CAkey", ca_key, "-set_serial", "33",
                           "-days", "1", "-out", cert)
            manifest = wallet.hashed_manifest({"pass.json": wallet.json_bytes(self.make_doc()), "icon.png": b"test"})
            signature = wallet.sign_manifest(manifest, self.make_doc(), cert, key, ca)
            self.assertGreater(len(signature), 500)
            with self.assertRaisesRegex(ValueError, "certificate does not match"):
                wallet.sign_manifest(manifest, self.make_doc() | {"teamIdentifier": "ZZZZZZZZZZ"}, cert, key, ca)


if __name__ == "__main__":
    unittest.main()
