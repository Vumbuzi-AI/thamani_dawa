curl -X POST \
  "https://api.thamanidawa.com/partner/v1/imports?mode=validate&ship_from_gln=0614141000012" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Idempotency-Key: $(uuidgen)" \
  -H "Content-Type: text/csv" \
  --data-binary @manifest.csv
