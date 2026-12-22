"""Collect private IAM access-review evidence without changing IAM."""

import json
import os
from datetime import datetime, timezone

import boto3


KEY_AGE_THRESHOLD_DAYS = 90
SCHEDULER_FIELDS = ("schedule_arn", "scheduled_time", "execution_id", "attempt_number")


def _invocation(event):
    if event == {}:
        return {"type": "manual"}
    if not isinstance(event, dict) or not all(
        isinstance(event.get(field), str)
        and event[field]
        and not event[field].startswith("<aws.scheduler.")
        for field in SCHEDULER_FIELDS
    ):
        raise ValueError("Expected an empty manual event or resolved Scheduler context")
    # Payload metadata helps correlate the report with Scheduler metrics;
    # the fields alone are not proof of who invoked the function.
    return {"type": "scheduled", **{field: event[field] for field in SCHEDULER_FIELDS}}


def _items(iam, operation, result_key, **params):
    for page in iam.get_paginator(operation).paginate(**params):
        yield from page[result_key]


def _collect_user(iam, user, now):
    params = {"UserName": user["UserName"]}
    try:
        iam.get_login_profile(**params)
        console_access = True
    except iam.exceptions.NoSuchEntityException:
        # IAM uses NoSuchEntity for an expected API-only account here.
        # Do not swallow this error on other calls or hide AccessDenied.
        console_access = False

    return {
        "user_name": user["UserName"],
        "created_at": user["CreateDate"].isoformat(),
        "password_last_used": user["PasswordLastUsed"].isoformat() if user.get("PasswordLastUsed") else None,
        "console_access": console_access,
        "mfa_enabled": any(True for _ in _items(iam, "list_mfa_devices", "MFADevices", **params)),
        "attached_policies": sorted(
            policy["PolicyName"]
            for policy in _items(iam, "list_attached_user_policies", "AttachedPolicies", **params)
        ),
        "inline_policies": sorted(_items(iam, "list_user_policies", "PolicyNames", **params)),
        # Key IDs are not needed to demonstrate the threshold. Keep only status and age.
        "access_keys": [
            {"status": key["Status"], "age_days": (now - key["CreateDate"]).days}
            for key in _items(iam, "list_access_keys", "AccessKeyMetadata", **params)
        ],
    }


def _findings(users):
    for user in users:
        if user["console_access"] and not user["mfa_enabled"]:
            yield {"code": "console_without_mfa", "user_name": user["user_name"]}
        for key in user["access_keys"]:
            if key["status"] == "Active" and key["age_days"] > KEY_AGE_THRESHOLD_DAYS:
                yield {
                    "code": "active_key_over_threshold",
                    "user_name": user["user_name"],
                    "age_days": key["age_days"],
                }


def handler(event, context):
    invocation = _invocation(event)
    now = datetime.now(timezone.utc)
    bucket = os.environ["EVIDENCE_BUCKET"]
    account_id = os.environ["SANDBOX_ACCOUNT_ID"]
    iam = boto3.client("iam")
    # Collect the whole population before writing; an unexpected IAM error
    # aborts the invocation rather than producing an apparently complete file.
    users = [_collect_user(iam, user, now) for user in _items(iam, "list_users", "Users")]
    findings = list(_findings(users))
    report = {
        "schema_version": 1,
        "report_type": "iam-user-inventory",
        "controls": ["AC-2", "AC-6"],
        "collection_started_at": now.isoformat(),
        "account_id": account_id,
        "invocation": invocation,
        "key_age_threshold_days": KEY_AGE_THRESHOLD_DAYS,
        "user_count": len(users),
        "finding_count": len(findings),
        "findings": findings,
        "users": users,
    }
    # Use a run-specific key rather than sharing one file across the UTC day.
    key = f"{os.environ['REPORT_PREFIX']}/{now:%Y-%m-%d}/{context.aws_request_id}/report.json"
    s3 = boto3.client("s3")
    result = s3.put_object(
        Bucket=bucket,
        Key=key,
        Body=json.dumps(report).encode("utf-8"),
        ContentType="application/json",
        ServerSideEncryption="AES256",
        ExpectedBucketOwner=account_id,
    )
    version = result.get("VersionId")
    if not version or version == "null":
        raise RuntimeError("S3 did not return a version ID; check bucket versioning before collecting")

    # The response is a private locator, not the report contents.
    return {
        "bucket": bucket,
        "key": key,
        "version_id": version,
        "user_count": len(users),
        "finding_count": len(findings),
    }
