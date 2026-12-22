import json
import os
import unittest
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from unittest.mock import Mock, patch

import boto3
from botocore.exceptions import ClientError
from botocore.stub import Stubber

from src import collector


NOW = datetime(2026, 12, 21, 9, 0, tzinfo=timezone.utc)
ACCOUNT = "000000000000"
BUCKET = "example-f5-evidence"


def iam_user(name, user_id):
    return {
        "UserName": name,
        "UserId": user_id,
        "Path": "/",
        "Arn": f"arn:aws:iam::{ACCOUNT}:user/{name}",
        "CreateDate": NOW - timedelta(days=365),
    }


class CollectorTests(unittest.TestCase):
    def setUp(self):
        # Real boto3 pagination and parameter validation; no network or AWS credentials.
        iam = boto3.client(
            "iam", region_name="us-east-2", aws_access_key_id="testing", aws_secret_access_key="testing"
        )
        self.iam = self.enterContext(Stubber(iam))
        self.s3 = Mock()
        self.s3.put_object.return_value = {"VersionId": "test-version"}
        self.clients = self.enterContext(
            patch.object(collector.boto3, "client", side_effect={"iam": iam, "s3": self.s3}.__getitem__)
        )
        self.enterContext(patch.object(collector, "datetime")).now.return_value = NOW
        self.enterContext(
            patch.dict(
                os.environ,
                {"EVIDENCE_BUCKET": BUCKET, "REPORT_PREFIX": "access-review", "SANDBOX_ACCOUNT_ID": ACCOUNT},
            )
        )
        self.context = SimpleNamespace(aws_request_id="test-request")

    def report(self):
        return json.loads(self.s3.put_object.call_args.kwargs["Body"])

    def test_paginated_inventory_and_findings(self):
        console = iam_user("console-fixture", "AIDAEXAMPLE0000000001")
        api_only = iam_user("api-fixture", "AIDAEXAMPLE0000000002")
        params = {"UserName": console["UserName"]}
        self.iam.add_response("list_users", {"Users": [console], "IsTruncated": True, "Marker": "next"}, {})
        self.iam.add_response("get_login_profile", {"LoginProfile": {
            "UserName": console["UserName"], "CreateDate": console["CreateDate"]
        }}, params)
        self.iam.add_response("list_mfa_devices", {"MFADevices": []}, params)
        self.iam.add_response("list_attached_user_policies", {
            "AttachedPolicies": [{"PolicyName": "ExampleRead"}],
            "IsTruncated": True,
            "Marker": "more-policies",
        }, params)
        self.iam.add_response("list_attached_user_policies", {
            "AttachedPolicies": [{"PolicyName": "ExampleDescribe"}]
        }, {**params, "Marker": "more-policies"})
        self.iam.add_response("list_user_policies", {"PolicyNames": ["ExampleInline"]}, params)
        self.iam.add_response("list_access_keys", {"AccessKeyMetadata": [
            {"AccessKeyId": "EXAMPLEKEY0000000001", "Status": "Active", "CreateDate": NOW - timedelta(days=91)},
            {"AccessKeyId": "EXAMPLEKEY0000000002", "Status": "Inactive", "CreateDate": NOW - timedelta(days=120)},
        ]}, params)
        self.iam.add_response("list_users", {"Users": [api_only]}, {"Marker": "next"})
        params = {"UserName": api_only["UserName"]}
        self.iam.add_client_error("get_login_profile", "NoSuchEntity", http_status_code=404, expected_params=params)
        self.iam.add_response("list_mfa_devices", {"MFADevices": []}, params)
        self.iam.add_response("list_attached_user_policies", {"AttachedPolicies": []}, params)
        self.iam.add_response("list_user_policies", {"PolicyNames": []}, params)
        self.iam.add_response("list_access_keys", {"AccessKeyMetadata": [
            {"AccessKeyId": "EXAMPLEKEY0000000003", "Status": "Active", "CreateDate": NOW - timedelta(days=90)},
        ]}, params)

        result = collector.handler({}, self.context)
        self.iam.assert_no_pending_responses()
        self.s3.put_object.assert_called_once()
        report = self.report()
        self.assertEqual(result, {
            "bucket": BUCKET,
            "key": "access-review/2026-12-21/test-request/report.json",
            "version_id": "test-version",
            "user_count": 2,
            "finding_count": 2,
        })
        self.assertEqual(report["account_id"], ACCOUNT)
        self.assertEqual(report["collection_started_at"], NOW.isoformat())
        self.assertEqual(report["invocation"], {"type": "manual"})
        self.assertEqual(report["findings"], [
            {"code": "console_without_mfa", "user_name": "console-fixture"},
            {"code": "active_key_over_threshold", "user_name": "console-fixture", "age_days": 91},
        ])
        self.assertEqual(report["users"][0]["attached_policies"], ["ExampleDescribe", "ExampleRead"])
        self.assertEqual(report["users"][0]["inline_policies"], ["ExampleInline"])
        self.assertEqual(report["users"][1]["access_keys"], [{"status": "Active", "age_days": 90}])
        self.assertFalse(report["users"][1]["console_access"])
        self.assertNotIn("EXAMPLEKEY", json.dumps(report))
        write = self.s3.put_object.call_args.kwargs
        self.assertEqual(write["ExpectedBucketOwner"], ACCOUNT)
        self.assertEqual(write["ServerSideEncryption"], "AES256")
        self.assertEqual(write["ContentType"], "application/json")

    def test_console_user_with_mfa_is_not_flagged(self):
        user = iam_user("mfa-fixture", "AIDAEXAMPLE0000000001")
        params = {"UserName": user["UserName"]}
        self.iam.add_response("list_users", {"Users": [user]}, {})
        self.iam.add_response("get_login_profile", {"LoginProfile": {
            "UserName": user["UserName"], "CreateDate": user["CreateDate"]
        }}, params)
        self.iam.add_response("list_mfa_devices", {"MFADevices": [{
            "UserName": user["UserName"], "SerialNumber": f"arn:aws:iam::{ACCOUNT}:mfa/example", "EnableDate": NOW
        }]}, params)
        self.iam.add_response("list_attached_user_policies", {"AttachedPolicies": []}, params)
        self.iam.add_response("list_user_policies", {"PolicyNames": []}, params)
        self.iam.add_response("list_access_keys", {"AccessKeyMetadata": []}, params)

        collector.handler({}, self.context)
        self.iam.assert_no_pending_responses()
        self.assertTrue(self.report()["users"][0]["mfa_enabled"])
        self.assertEqual(self.report()["findings"], [])

    def test_empty_population_and_scheduled_provenance(self):
        event = {
            "scheduled_time": "2026-12-21T09:00:00Z",
            "schedule_arn": f"arn:aws:scheduler:us-east-2:{ACCOUNT}:schedule/cgep-f5-access-review/once",
            "execution_id": "scheduled-test",
            "attempt_number": "1",
        }
        self.iam.add_response("list_users", {"Users": []}, {})
        result = collector.handler(event, self.context)
        self.assertEqual(result["user_count"], 0)
        self.assertEqual(result["finding_count"], 0)
        self.assertEqual(self.report()["users"], [])
        self.assertEqual(self.report()["invocation"], {"type": "scheduled", **event})

        self.iam.add_response("list_users", {"Users": []}, {})
        other = collector.handler({}, SimpleNamespace(aws_request_id="another-request"))
        self.assertNotEqual(result["key"], other["key"])
        self.iam.assert_no_pending_responses()

    def test_incomplete_scheduled_event_is_not_treated_as_manual(self):
        with self.assertRaisesRegex(ValueError, "Scheduler context"):
            collector.handler({"scheduled_time": "<aws.scheduler.scheduled-time>"}, self.context)
        self.clients.assert_not_called()

    def test_iam_denial_after_first_page_writes_no_report(self):
        self.iam.add_response("list_users", {"Users": [], "IsTruncated": True, "Marker": "next"}, {})
        self.iam.add_response(
            "list_users", {"Users": [iam_user("denied-fixture", "AIDAEXAMPLE0000000001")]}, {"Marker": "next"}
        )
        self.iam.add_client_error(
            "get_login_profile", "AccessDenied", http_status_code=403, expected_params={"UserName": "denied-fixture"}
        )
        with self.assertRaisesRegex(ClientError, "AccessDenied"):
            collector.handler({}, self.context)
        self.iam.assert_no_pending_responses()
        self.s3.put_object.assert_not_called()

    def test_s3_write_denial_cannot_return_success(self):
        self.iam.add_response("list_users", {"Users": []}, {})
        self.s3.put_object.side_effect = ClientError({"Error": {"Code": "AccessDenied"}}, "PutObject")
        with self.assertRaisesRegex(ClientError, "AccessDenied"):
            collector.handler({}, self.context)
        self.iam.assert_no_pending_responses()

    def test_unversioned_result_cannot_return_success(self):
        self.iam.add_response("list_users", {"Users": []}, {})
        self.s3.put_object.return_value = {"VersionId": "null"}
        with self.assertRaisesRegex(RuntimeError, "version ID"):
            collector.handler({}, self.context)
        self.iam.assert_no_pending_responses()
