"""Unit tests for app.py. No AWS needed: DynamoDB and the secret are mocked.

Run: python -m unittest discover -s lambda/contact_form -v
"""

import base64
import json
import unittest
from unittest import mock

import app

SECRET = "test-secret"
VALID = {"name": "Ada Lovelace", "email": "ada@example.com", "message": "Hello!"}


def make_event(body, secret=SECRET, encode=False):
    raw = body if isinstance(body, str) else json.dumps(body)
    if encode:
        raw = base64.b64encode(raw.encode()).decode()
    headers = {"content-type": "application/json"}
    if secret is not None:
        headers["x-origin-verify"] = secret
    return {"headers": headers, "body": raw, "isBase64Encoded": encode}


class HandlerTests(unittest.TestCase):
    def setUp(self):
        self.table = mock.Mock()
        for patcher in (
            mock.patch.object(app, "_get_table", return_value=self.table),
            mock.patch.object(app, "_get_origin_secret", return_value=SECRET),
        ):
            patcher.start()
            self.addCleanup(patcher.stop)

    def call(self, event):
        result = app.handler(event, None)
        return result["statusCode"], json.loads(result["body"])

    def test_saves_valid_message(self):
        status, body = self.call(make_event(VALID))

        self.assertEqual(status, 201)
        item = self.table.put_item.call_args.kwargs["Item"]
        self.assertEqual(item["id"], body["id"])
        self.assertEqual(item["email"], "ada@example.com")
        self.assertIn("created_at", item)

    def test_trims_whitespace(self):
        self.call(make_event({**VALID, "name": "  Ada  "}))

        self.assertEqual(self.table.put_item.call_args.kwargs["Item"]["name"], "Ada")

    def test_accepts_base64_body(self):
        status, _ = self.call(make_event(VALID, encode=True))

        self.assertEqual(status, 201)

    def test_refuses_request_without_origin_header(self):
        status, _ = self.call(make_event(VALID, secret=None))

        self.assertEqual(status, 403)
        self.table.put_item.assert_not_called()

    def test_refuses_wrong_origin_header(self):
        status, _ = self.call(make_event(VALID, secret="guess"))

        self.assertEqual(status, 403)
        self.table.put_item.assert_not_called()

    def test_rejects_body_that_is_not_json(self):
        status, _ = self.call(make_event("not json"))

        self.assertEqual(status, 400)

    def test_reports_each_missing_field(self):
        status, body = self.call(make_event({}))

        self.assertEqual(status, 400)
        self.assertEqual(set(body["fields"]), {"name", "email", "message"})
        self.table.put_item.assert_not_called()

    def test_rejects_bad_email(self):
        status, body = self.call(make_event({**VALID, "email": "not-an-email"}))

        self.assertEqual(status, 400)
        self.assertIn("email", body["fields"])

    def test_rejects_message_that_is_too_long(self):
        status, body = self.call(make_event({**VALID, "message": "x" * 2001}))

        self.assertEqual(status, 400)
        self.assertIn("message", body["fields"])

    def test_spam_trap_drops_message_quietly(self):
        status, _ = self.call(make_event({**VALID, "website": "http://spam.example"}))

        self.assertEqual(status, 200)
        self.table.put_item.assert_not_called()

    def test_database_error_returns_500(self):
        self.table.put_item.side_effect = RuntimeError("DynamoDB is down")

        with self.assertLogs(level="ERROR"):
            status, _ = self.call(make_event(VALID))

        self.assertEqual(status, 500)


if __name__ == "__main__":
    unittest.main()
