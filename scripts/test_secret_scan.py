#!/usr/bin/env python3
"""Tests for scripts/secret_scan.py. No real keys, no git: every value is made up and joined here, so this file does not
match its own patterns.

Run: python3 scripts/test_secret_scan.py
"""
import contextlib, io, os, subprocess, sys, tempfile, unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import secret_scan as scan

BODY = "Ab3dEf6hIj9kLm2nOp5qRs8tUv1wXy4zAb3dEf6hIj9k"
FAKE = {
    "openai_key": ["sk-" + BODY, "sk-" + "proj-" + BODY[:20] + "_" + BODY[:10] + "-" + BODY[:10]],
    "aws_access": ["AKIA" + "ABCDEFGH12345678"],
    "google_api": ["AIza" + BODY[:35]],
    "google_oauth_secret": ["GOCSPX-" + BODY[:28]],
    "google_ads_token": ["developer_token" + ": " + BODY[:22], '"developer_token"' + ': "' + BODY[:22] + '"'],
    "github_token": ["ghp_" + BODY[:36], "github_pat_" + BODY + BODY[:20]],
    "asc_key": ["ASC_KEY_BASE64" + "=" + BODY * 2],
    "generic_api": ["api_key" + ' = "' + BODY[:20] + '"', '"api_key"' + ': "' + BODY[:20] + '"'],
    "private_key": ["-----BEGIN " + kind + "PRIVATE KEY-----" for kind in ("", "RSA ", "EC ", "OPENSSH ", "ENCRYPTED ")],
}


def run(*args):
    out, err = io.StringIO(), io.StringIO()
    with mock.patch.object(sys, "argv", ["secret_scan.py", *map(str, args)]), \
         contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        code = scan.main()
    return code, out.getvalue() + err.getvalue()


class SecretScan(unittest.TestCase):
    def test_every_kind_of_key_is_found(self):
        for kind, values in FAKE.items():
            for value in values:
                found = scan.scan_text("first line\n" + value + "\n")
                self.assertIn((kind, 2), found, value[:14])

    def test_ordinary_text_is_not_a_key(self):
        for text in ("task-based-retrieval-for-long-documents", "risk-assessment-of-the-whole-pipeline",
                     "APP_STORE_CONNECT_API_KEY_ID", "ASC_KEY_BASE64, which no lane references", "developer_token = config.get('x')",
                     "-----BEGIN PUBLIC KEY-----", "api_key: asc_api_key,", "ghp_short"):
            self.assertEqual(scan.scan_text(text), [], text)

    def test_the_output_names_the_place_and_never_the_key(self):
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "notes.txt").write_text("one\ntwo\n" + FAKE["openai_key"][1] + "\n", encoding="utf-8")
            code, text = run(folder)
        self.assertEqual(code, 1)
        self.assertIn("notes.txt:3: [openai_key]", text)
        self.assertNotIn(BODY[:10], text)

    def test_a_clean_folder_passes(self):
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "notes.txt").write_text("nothing here\n", encoding="utf-8")
            self.assertEqual(run(folder)[0], 0)

    def test_staged_reads_what_is_staged_and_not_the_file_on_disk(self):
        blobs = {"a.py": FAKE["google_oauth_secret"][0].encode(), "b.txt": b"clean", "c.png": b"sk-" + BODY.encode()}

        def git(args, **_):
            if "diff" in args:
                return subprocess.CompletedProcess(args, 0, "\0".join(blobs).encode() + b"\0", b"")
            return subprocess.CompletedProcess(args, 0, blobs[args[-1][1:]], b"")

        with tempfile.TemporaryDirectory() as folder, mock.patch.object(scan.subprocess, "run", git):
            code, text = run("--staged", folder)
            self.assertEqual(code, 1)
            self.assertIn("a.py:1: [google_oauth_secret]", text)
            self.assertNotIn("c.png", text)
            blobs["a.py"] = b"clean"
            self.assertEqual(run("--staged", folder)[0], 0)


if __name__ == "__main__":
    unittest.main()
