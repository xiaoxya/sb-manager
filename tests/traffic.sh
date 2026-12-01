#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../sb.sh"
fixture='{"vnstatversion":"2.13","interfaces":[{"name":"eth0","traffic":{"month":[{"date":{"year":2026,"month":11},"rx":99,"tx":99},{"date":{"year":2026,"month":12},"rx":1073741824,"tx":536870912}]}},{"name":"eth1","traffic":{"month":[{"date":{"year":2026,"month":12},"rx":999,"tx":999}]}}]}'
[[ $(traffic_month_bytes 2026 12 eth0 <<< "$fixture") == 1610612736 ]]
[[ $(traffic_format 1610612736) == "1.5 GiB" ]]
[[ $(traffic_format 0) == "0 B" ]]
if traffic_month_bytes 2027 1 eth0 <<< "$fixture"; then exit 1; fi
if traffic_month_bytes 2026 12 missing <<< "$fixture"; then exit 1; fi
echo '[PASS] monthly traffic month/interface selection and byte formatting'
