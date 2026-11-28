#!/bin/bash
# Bard Guard step 4 BIG TEST -- EC2 user-data (paste as-is).
# Downloads the driver from S3 and runs it; the driver logs to
# s3://YOUR-S3-BUCKET/step4/run_big.log
export HOME=/root
cd /root
for i in 1 2 3 4 5; do
  aws s3 cp s3://YOUR-S3-BUCKET/step4/code/run_big.sh /root/run_big.sh && break
  sleep 10
done
if [ ! -s /root/run_big.sh ]; then
  echo "user-data: could not download run_big.sh $(date -u)" > /root/ud_fail.log
  aws s3 cp /root/ud_fail.log s3://YOUR-S3-BUCKET/step4/run_big.log || true
  shutdown -h now
  exit 1
fi
nohup bash /root/run_big.sh > /root/run_big.nohup 2>&1 &
