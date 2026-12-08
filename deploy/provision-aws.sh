#!/usr/bin/env bash
# Creates the whole KYISA AWS footprint from the CLI, sized to stay inside the
# AWS Free plan credits (t4g.micro is Free Tier eligible; usage draws down credits).
#
# Creates (idempotent: re-running reuses what already exists):
#   - $20/month budget alert         - admin key pair (saved as kyisa-admin.pem)
#   - security group kyisa-web       - CI deploy key (saved as kyisa_deploy / .pub)
#   - EC2 t4g.micro, Ubuntu 24.04 ARM, 20 GB encrypted gp3, IMDSv2, standard CPU credits
#     (bootstrap-ec2.sh runs automatically on first boot via user-data)
#   - Elastic IP                     - daily EBS snapshots, 7 kept (Data Lifecycle Manager)
#
# Prereqs: AWS CLI v2 logged in as an IAM/SSO admin user (NOT the root user):  aws login
# Usage (Git Bash or Linux/macOS, from the repo root):
#   BUDGET_EMAIL=you@example.org bash deploy/provision-aws.sh
# Optional: AWS_REGION (default af-south-1), INSTANCE_TYPE (default t4g.micro)
set -euo pipefail
export MSYS_NO_PATHCONV=1          # stop Git Bash mangling /aws/... SSM paths
export AWS_PAGER=""

REGION="${AWS_REGION:-af-south-1}"
TYPE="${INSTANCE_TYPE:-t4g.micro}"
EMAIL="${BUDGET_EMAIL:?Set BUDGET_EMAIL to the address that should get cost alerts}"
NAME=kyisa-web
OUT="$(cd "$(dirname "$0")/.." && pwd)/.aws-provision"   # git-ignored
mkdir -p "$OUT"
aws() { command aws --region "$REGION" "$@"; }
winpath() { if command -v cygpath >/dev/null; then cygpath -w "$1"; else echo "$1"; fi; }

ACCOUNT=$(command aws sts get-caller-identity --query Account --output text)
CALLER=$(command aws sts get-caller-identity --query Arn --output text)
case "$CALLER" in *":root") echo "Refusing to run as the root user. Use an IAM/SSO admin."; exit 1;; esac
echo "==> Account $ACCOUNT, region $REGION, caller $CALLER"

echo "==> Region opt-in"
STATUS=$(command aws account get-region-opt-status --region-name "$REGION" --query RegionOptStatus --output text 2>/dev/null || echo ENABLED_BY_DEFAULT)
case "$STATUS" in
  ENABLED|ENABLED_BY_DEFAULT) ;;
  *) echo "Region $REGION is $STATUS. Enable it (aws account enable-region --region-name $REGION), wait until ENABLED, re-run."; exit 1;;
esac

echo "==> Budget alert (\$20/month, email at 80% actual and 100% forecast)"
if ! command aws budgets describe-budget --account-id "$ACCOUNT" --budget-name kyisa-monthly >/dev/null 2>&1; then
  command aws budgets create-budget --account-id "$ACCOUNT" \
    --budget '{"BudgetName":"kyisa-monthly","BudgetLimit":{"Amount":"20","Unit":"USD"},"TimeUnit":"MONTHLY","BudgetType":"COST"}' \
    --notifications-with-subscribers "[
      {\"Notification\":{\"NotificationType\":\"ACTUAL\",\"ComparisonOperator\":\"GREATER_THAN\",\"Threshold\":80,\"ThresholdType\":\"PERCENTAGE\"},\"Subscribers\":[{\"SubscriptionType\":\"EMAIL\",\"Address\":\"$EMAIL\"}]},
      {\"Notification\":{\"NotificationType\":\"FORECASTED\",\"ComparisonOperator\":\"GREATER_THAN\",\"Threshold\":100,\"ThresholdType\":\"PERCENTAGE\"},\"Subscribers\":[{\"SubscriptionType\":\"EMAIL\",\"Address\":\"$EMAIL\"}]}]"
fi

echo "==> Admin key pair"
if ! aws ec2 describe-key-pairs --key-names kyisa-admin >/dev/null 2>&1; then
  aws ec2 create-key-pair --key-name kyisa-admin --key-type ed25519 \
    --query KeyMaterial --output text > "$OUT/kyisa-admin.pem"
  chmod 600 "$OUT/kyisa-admin.pem"
fi

echo "==> CI deploy key"
[ -f "$OUT/kyisa_deploy" ] || ssh-keygen -q -t ed25519 -f "$OUT/kyisa_deploy" -N "" -C "github-actions-kyisa"

echo "==> Security group"
VPC=$(aws ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId' --output text)
SG=$(aws ec2 describe-security-groups --filters Name=group-name,Values=$NAME Name=vpc-id,Values="$VPC" \
      --query 'SecurityGroups[0].GroupId' --output text)
if [ "$SG" = "None" ]; then
  SG=$(aws ec2 create-security-group --group-name $NAME --description "KYISA web: SSH keys-only, HTTP, HTTPS" \
        --vpc-id "$VPC" --query GroupId --output text)
  aws ec2 authorize-security-group-ingress --group-id "$SG" --ip-permissions \
    'IpProtocol=tcp,FromPort=22,ToPort=22,IpRanges=[{CidrIp=0.0.0.0/0,Description=ssh-keys-only}]' \
    'IpProtocol=tcp,FromPort=80,ToPort=80,IpRanges=[{CidrIp=0.0.0.0/0}]' \
    'IpProtocol=tcp,FromPort=443,ToPort=443,IpRanges=[{CidrIp=0.0.0.0/0}]' \
    'IpProtocol=udp,FromPort=443,ToPort=443,IpRanges=[{CidrIp=0.0.0.0/0,Description=http3}]' >/dev/null
fi

echo "==> EC2 instance"
IID=$(aws ec2 describe-instances --filters Name=tag:Name,Values=$NAME \
       Name=instance-state-name,Values=pending,running,stopping,stopped \
       --query 'Reservations[0].Instances[0].InstanceId' --output text)
if [ "$IID" = "None" ]; then
  case "$TYPE" in t4g*|c7g*|m7g*|t9g*) ARCH=arm64;; *) ARCH=amd64;; esac
  AMI=$(aws ssm get-parameter --name "/aws/service/canonical/ubuntu/server/24.04/stable/current/$ARCH/hvm/ebs-gp3/ami-id" \
         --query Parameter.Value --output text)
  # First-boot user-data: run bootstrap-ec2.sh with the CI public key.
  {
    echo '#!/bin/bash'
    echo 'cat > /root/bootstrap-ec2.sh <<'"'"'BOOT'"'"''
    cat "$(dirname "$0")/bootstrap-ec2.sh"
    echo 'BOOT'
    echo "bash /root/bootstrap-ec2.sh '$(cat "$OUT/kyisa_deploy.pub")' > /var/log/kyisa-bootstrap.log 2>&1"
  } > "$OUT/user-data.sh"
  IID=$(aws ec2 run-instances --image-id "$AMI" --instance-type "$TYPE" \
    --key-name kyisa-admin --security-group-ids "$SG" \
    --credit-specification CpuCredits=standard \
    --metadata-options HttpTokens=required,HttpEndpoint=enabled \
    --block-device-mappings 'DeviceName=/dev/sda1,Ebs={VolumeSize=20,VolumeType=gp3,Encrypted=true,DeleteOnTermination=false}' \
    --user-data "file://$(winpath "$OUT/user-data.sh")" \
    --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=$NAME},{Key=Project,Value=kyisa}]" \
                         "ResourceType=volume,Tags=[{Key=Name,Value=$NAME-root},{Key=Backup,Value=kyisa},{Key=Project,Value=kyisa}]" \
    --query 'Instances[0].InstanceId' --output text)
  aws ec2 modify-instance-attribute --instance-id "$IID" --disable-api-termination
fi
aws ec2 wait instance-running --instance-ids "$IID"
echo "    $IID running"

echo "==> Elastic IP"
EIP=$(aws ec2 describe-addresses --filters Name=tag:Name,Values=$NAME --query 'Addresses[0].PublicIp' --output text)
if [ "$EIP" = "None" ]; then
  ALLOC=$(aws ec2 allocate-address --domain vpc \
           --tag-specifications "ResourceType=elastic-ip,Tags=[{Key=Name,Value=$NAME}]" --query AllocationId --output text)
  aws ec2 associate-address --instance-id "$IID" --allocation-id "$ALLOC" >/dev/null
  EIP=$(aws ec2 describe-addresses --allocation-ids "$ALLOC" --query 'Addresses[0].PublicIp' --output text)
fi
echo "    $EIP"

echo "==> Daily snapshots (7 kept)"
if [ "$(aws dlm get-lifecycle-policies --target-tags Backup=kyisa --query 'length(Policies)' --output text)" = "0" ]; then
  aws dlm create-default-role --resource-type snapshot >/dev/null 2>&1 || true
  sleep 10   # new IAM role propagation
  aws dlm create-lifecycle-policy --description "kyisa daily snapshots" --state ENABLED \
    --execution-role-arn "arn:aws:iam::$ACCOUNT:role/AWSDataLifecycleManagerDefaultRole" \
    --policy-details '{"ResourceTypes":["VOLUME"],"TargetTags":[{"Key":"Backup","Value":"kyisa"}],
      "Schedules":[{"Name":"daily","CreateRule":{"Interval":24,"IntervalUnit":"HOURS","Times":["00:00"]},
      "RetainRule":{"Count":7},"CopyTags":true}]}' >/dev/null
fi

echo "==> Waiting for SSH host key"
for _ in $(seq 1 30); do
  ssh-keyscan -t ed25519 "$EIP" 2>/dev/null > "$OUT/known_hosts" && [ -s "$OUT/known_hosts" ] && break
  sleep 10
done

cat <<EOF

============================================================
Done. Files are in $OUT (git-ignored, keep them private).

Bootstrap runs on first boot (~3-5 min). Check it:
  ssh -i "$OUT/kyisa-admin.pem" ubuntu@$EIP 'tail -5 /var/log/kyisa-bootstrap.log'

GitHub -> Settings -> Environments -> production -> secrets:
  EC2_HOST         $EIP
  EC2_USER         deploy
  EC2_SSH_KEY      contents of $OUT/kyisa_deploy
  EC2_KNOWN_HOSTS  contents of $OUT/known_hosts

Next: fill /opt/kyisa/.env on the server (deploy/README.md step 3).
============================================================
EOF
