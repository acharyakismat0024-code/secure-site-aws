"""Contact form handler.

API Gateway (HTTP API, payload v2) calls handler(); valid messages are saved
to DynamoDB. Requests that didn't come through CloudFront are refused.
"""

import base64
import hmac
import json
import logging
import os
import re
import uuid
from datetime import datetime, timezone

# Imported here so the slow SDK load happens while the container starts, not
# inside the first request's time limit. The unit tests run without it.
try:
    import boto3
except ImportError:
    boto3 = None

logger = logging.getLogger()
logger.setLevel(logging.INFO)

MAX_LENGTHS = {"name": 100, "email": 254, "message": 2000}
EMAIL_RE = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")

# Created on first use and reused while the Lambda container stays warm.
_table = None
_origin_secret = None


def _get_table():
    global _table
    if _table is None:
        _table = boto3.resource("dynamodb").Table(os.environ["TABLE_NAME"])
    return _table


def _get_origin_secret():
    global _origin_secret
    if _origin_secret is None:
        secret = boto3.client("secretsmanager").get_secret_value(SecretId=os.environ["SECRET_ARN"])
        _origin_secret = secret["SecretString"]
    return _origin_secret


def _response(status, body):
    return {
        "statusCode": status,
        "headers": {"content-type": "application/json", "cache-control": "no-store"},
        "body": json.dumps(body),
    }


def validate(payload):
    """Return (cleaned fields, errors). errors is empty when the input is fine."""
    if not isinstance(payload, dict):
        return {}, {"form": "Expected a JSON object."}

    data, errors = {}, {}
    for field, max_length in MAX_LENGTHS.items():
        value = payload.get(field)
        value = value.strip() if isinstance(value, str) else ""
        if not value:
            errors[field] = "This field is required."
        elif len(value) > max_length:
            errors[field] = f"Keep this under {max_length} characters."
        data[field] = value

    if "email" not in errors and not EMAIL_RE.match(data["email"]):
        errors["email"] = "Enter a valid email address."

    return data, errors


def handler(event, context):
    headers = event.get("headers") or {}
    supplied = headers.get("x-origin-verify", "")
    if not hmac.compare_digest(supplied.encode(), _get_origin_secret().encode()):
        logger.warning("Refused request that did not come through CloudFront")
        return _response(403, {"error": "Forbidden"})

    body = event.get("body") or ""
    if event.get("isBase64Encoded"):
        body = base64.b64decode(body).decode("utf-8", errors="replace")

    try:
        payload = json.loads(body)
    except json.JSONDecodeError:
        return _response(400, {"error": "Request body must be JSON."})

    # Spam trap: the "website" field is hidden from people. Pretend it worked.
    if isinstance(payload, dict) and payload.get("website"):
        logger.info("Spam trap filled in, message dropped")
        return _response(200, {"ok": True})

    data, errors = validate(payload)
    if errors:
        return _response(400, {"error": "Invalid input.", "fields": errors})

    item = {
        "id": str(uuid.uuid4()),
        "created_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        **data,
    }

    try:
        _get_table().put_item(Item=item)
    except Exception:
        logger.exception("Could not save message")
        return _response(500, {"error": "Could not save your message."})

    # Log the id only: the name, email and message are personal data.
    logger.info("Saved message", extra={"message_id": item["id"]})
    return _response(201, {"ok": True, "id": item["id"]})
