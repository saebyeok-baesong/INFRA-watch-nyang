#!/usr/bin/env bash
# maemusae-ses-smtp 의 새 액세스 키로 SES SMTP 비밀번호를 만들어 maemusae/smtp 에 넣고, 이전 키는 지운다
set -euo pipefail

NAME="${NAME:-maemusae}"
REGION="${AWS_REGION:-ap-northeast-2}"
USER="$NAME-ses-smtp"

old="$(aws iam list-access-keys --user-name "$USER" --query 'AccessKeyMetadata[].AccessKeyId' --output text)"
aws iam create-access-key --user-name "$USER" --query 'AccessKey.[AccessKeyId,SecretAccessKey]' --output text |
  REGION="$REGION" python3 -c '
import base64, hashlib, hmac, json, os, sys
key_id, secret = sys.stdin.read().split()
sig = ("AWS4" + secret).encode()
for msg in ("11111111", os.environ["REGION"], "ses", "aws4_request", "SendRawEmail"):
    sig = hmac.new(sig, msg.encode(), hashlib.sha256).digest()
print(json.dumps({"MAIL_SMTP_USERNAME": key_id, "MAIL_SMTP_PASSWORD": base64.b64encode(b"\x04" + sig).decode()}))
' | aws secretsmanager put-secret-value --region "$REGION" --secret-id "$NAME/smtp" --secret-string file:///dev/stdin --query VersionId --output text

for id in $old; do
  aws iam delete-access-key --user-name "$USER" --access-key-id "$id"
done
