#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
if [[ -z ${PP_PAL_TEST_BUDGET:-} ]]; then
  exec python3 "$root/tests/run.py" -- bash "$root/tests/security-create.sh" "$@"
fi
if [[ $# -gt 0 ]]; then export PP_PAL_RUNTIME=$1; fi
launcher=${PP_PAL_LAUNCHER:-$root/pp-pal}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$root/fixtures/v1/portfolio.xml" "$work/portfolio.xml"
cd "$work"
export PP_PAL_NOW=2026-10-08T12:00:00Z
buy() { "$launcher" purchase --file portfolio.xml --securities-account 'Synthetic Securities A' --cash-account 'Synthetic Cash A' --date 2025-03-01 --quantity 2.5 --price 10 --fees 1 --taxes .5 "$@"; }
buy --create-security --name 'New Synthetic Instrument' --currency EUR > preview
rg -Fq ' (create)' preview
rg -Fq 'SECURITY New Synthetic Instrument |' preview
rg -Fq 'BOOKED DEBIT EUR 26.50' preview
cmp portfolio.xml "$root/fixtures/v1/portfolio.xml"
test "$(find . -name '*.????-??-??.bak' | wc -l)" = 0
echo 'PASS explicit identifier-free security creation preview preserves financial input'
buy --create-security --name 'New Synthetic Instrument' --currency EUR --apply --desktop-closed > applied
rg -q '^APPLIED PURCHASE$' applied
cmp portfolio.xml.2026-10-08.bak "$root/fixtures/v1/portfolio.xml"
python3 "$root/tests/oracle.py" "$PP_PAL_RUNTIME" SecurityCreatedOracle "$root/fixtures"/v1/portfolio.xml "$work"/portfolio.xml
echo 'PASS persisted identifier-free definition and linked purchase reload with pinned core'
# Broad behavior uses the real container boundary after the owner integration case.
launcher=${PP_PAL_BEHAVIOR_LAUNCHER:-$root/tools/run-engine}
cp "$root/fixtures/v1/portfolio.xml" reuse.xml
"$launcher" purchase --file reuse.xml --create-security --name 'Requested broker spelling' --currency EUR --isin DE0000000001 --wkn TEST01 --securities-account 'Synthetic Securities A' --cash-account 'Synthetic Cash A' --date 2025-03-01 --quantity 2.5 --price 10 --fees 1 --taxes .5 > reused-preview
rg -Fq 'SECURITY Synthetic Euro Instrument | 00000000-0000-4000-8000-000000000001 | EUR (existing)' reused-preview
"$launcher" purchase --file reuse.xml --create-security --name 'Requested broker spelling' --currency EUR --isin DE0000000001 --wkn TEST01 --securities-account 'Synthetic Securities A' --cash-account 'Synthetic Cash A' --date 2025-03-01 --quantity 2.5 --price 10 --fees 1 --taxes .5 --apply --desktop-closed > reused
python3 "$root/tests/oracle.py" "$PP_PAL_RUNTIME" PurchaseAppliedOracle "$root/fixtures"/v1/portfolio.xml "$work"/reuse.xml 1
cp "$root/fixtures/v1/portfolio.xml" failed.xml
reject() {
  local rc=0
  "$launcher" purchase --file failed.xml --securities-account 'Synthetic Securities A' --cash-account 'Synthetic Cash A' --date 2025-03-01 --quantity 2.5 --price 10 --fees 1 --taxes .5 --apply --desktop-closed "$@" > error 2>&1 || rc=$?
  test "$rc" = 2 || { cat error >&2; echo "Expected creation rejection 2, got $rc" >&2; exit 1; }
  cmp failed.xml "$root/fixtures/v1/portfolio.xml"
  test ! -e failed.xml.2026-10-08.bak
}
reject --create-security --currency EUR
reject --create-security --name 'Missing currency'
reject --create-security --name ' ' --currency EUR
reject --create-security --name New --currency INVALID
reject --create-security --name New --currency USD
reject --create-security --name New --currency EUR --total 1
reject --create-security --name New --currency EUR --security-id missing
reject --name New --currency EUR
reject --create-security --name New --currency EUR --isin DE0000000001 --wkn NEW001
reject --create-security --name New --currency EUR --isin DE0000000001 --wkn TEST02
reject --create-security --name New --currency EUR --security unknown
reject --create-security --name New --currency EUR --ticker ' '
cp "$root/fixtures/v1/ambiguous-purchase.xml" ambiguous.xml
rc=0
"$launcher" purchase --file ambiguous.xml --create-security --name New --currency EUR --isin DE0000000001 --securities-account 'Synthetic Securities A' --cash-account 'Synthetic Cash A' --date 2025-03-01 --quantity 1 --price 10 --apply --desktop-closed > error 2>&1 || rc=$?
test "$rc" = 2
rg -Fq 'Ambiguous security' error
cmp ambiguous.xml "$root/fixtures/v1/ambiguous-purchase.xml"
echo 'PASS external identifiers reuse retained definitions; missing/conflicting/ambiguous definitions cannot write'

cp "$root/fixtures/v1/portfolio.xml" identifiers.xml
"$launcher" purchase --file identifiers.xml --create-security --name 'New Synthetic Instrument' --currency eur --isin de0000000099 --wkn new099 --ticker new.syn --securities-account 'Synthetic Securities A' --cash-account 'Synthetic Cash A' --date 2025-03-01 --quantity 2.5 --price 10 --fees 1 --taxes .5 --apply --desktop-closed > identifiers-applied
python3 "$root/tests/oracle.py" "$PP_PAL_RUNTIME" SecurityCreatedOracle "$root/fixtures"/v1/portfolio.xml "$work"/identifiers.xml identifiers
cp identifiers.xml identifiers-before
"$launcher" purchase --file identifiers.xml --create-security --name 'Requested broker spelling' --currency EUR --isin DE0000000099 --wkn NEW099 --ticker NEW.SYN --securities-account 'Synthetic Securities A' --cash-account 'Synthetic Cash A' --date 2025-03-01 --quantity 1 --price 10 > created-reuse
rg -Fq 'SECURITY New Synthetic Instrument |' created-reuse
rg -Fq ' (existing)' created-reuse
cmp identifiers.xml identifiers-before
"$launcher" purchase --file ambiguous.xml --create-security --name New --currency EUR --isin DE0000000001 --security-id 00000000-0000-4000-8000-000000000001 --securities-account 'Synthetic Securities A' --cash-account 'Synthetic Cash A' --date 2025-03-01 --time 00:00:00 --quantity 1 --price 10 > disambiguated
rg -Fq '| 00000000-0000-4000-8000-000000000001 | EUR (existing)' disambiguated
rg -Fq 'DATE 2025-03-01T00:00:00 (supplied date and time)' disambiguated
cmp ambiguous.xml "$root/fixtures/v1/ambiguous-purchase.xml"
echo 'PASS optional identifier definitions persist and can be reused; stable IDs disambiguate and explicit midnight survives'

# PDF import creates a definition only on request, from PP-extracted identity.
sed -e 's/DE0000000001/DE0000000091/' -e 's/>TEST01</>TEST91</' "$root/fixtures/v1/portfolio.xml" > pdf-base.xml
cp "$root/fixtures/v1/baader-buy.pdf" buy.pdf
cp "$root/fixtures/v1/pdf-purchase/two-purchases.pdf" two.pdf
cp "$root/fixtures/v1/pdf-dividend/basic.pdf" dividend.pdf
pdf() { local file=$1; shift; "$launcher" import --file "$file" --securities-account 'Synthetic Securities A' --cash-account 'Synthetic Cash A' "$@"; }
pdf_reject() {
  local file=$1 expected=$2; shift 2; local rc=0
  cp pdf-base.xml "$file"
  pdf "$file" "$@" --apply --desktop-closed > error 2>&1 || rc=$?
  test "$rc" = 2 || { cat error >&2; echo "Expected PDF creation rejection 2, got $rc" >&2; exit 1; }
  rg -Fq "$expected" error || { cat error >&2; exit 1; }
  cmp "$file" pdf-base.xml
  test ! -e "$file.2026-10-08.bak"
}
pdf_reject unrequested.xml "Extracted security 'Synthetic Euro Instrument" --pdf buy.pdf
rg -Fq 'ISIN DE0000000001 WKN TEST01 is not in the portfolio; add --create-security' error
pdf_reject dividend-create.xml 'only creates a security for a purchase' --pdf dividend.pdf --create-security
pdf_reject selector-create.xml 'CLI conflicts with extracted isin' --pdf buy.pdf --create-security --security 'Synthetic Euro Instrument'
pdf_reject name-create.xml 'Unknown option' --pdf buy.pdf --create-security --name Other
cp pdf-base.xml created.xml
pdf created.xml --pdf buy.pdf --create-security > pdf-preview
rg -q '^SECURITY Synthetic Euro Instrument.* \| EUR \(create\)$' pdf-preview
rg -Fq 'BOOKED DEBIT EUR 51.00 (PDF)' pdf-preview
cmp created.xml pdf-base.xml
pdf created.xml --pdf buy.pdf --create-security --apply --desktop-closed > pdf-applied
cmp created.xml.2026-10-08.bak pdf-base.xml
python3 "$root/tests/oracle.py" "$PP_PAL_RUNTIME" PdfSecurityCreatedOracle "$work"/pdf-base.xml "$work"/created.xml 1
cp created.xml created-before
pdf created.xml --pdf buy.pdf --create-security --apply --desktop-closed > reimport
rg -q '^SKIPPED ' reimport
cmp created.xml created-before
cp "$root/fixtures/v1/portfolio.xml" known.xml
pdf known.xml --pdf buy.pdf --create-security > known-preview
rg -Fq 'SECURITY Synthetic Euro Instrument | 00000000-0000-4000-8000-000000000001 | EUR (existing)' known-preview
cmp known.xml "$root/fixtures/v1/portfolio.xml"
echo 'PASS PDF import creates an unknown purchase security only on request; re-imports and known identifiers reuse it'
cp pdf-base.xml shared.xml
pdf shared.xml --pdf two.pdf --create-security --allow-suspected-duplicates --apply --desktop-closed > shared-applied
python3 "$root/tests/oracle.py" "$PP_PAL_RUNTIME" PdfSecurityCreatedOracle "$work"/pdf-base.xml "$work"/shared.xml 2
echo 'PASS multi-statement PDF members share one created definition'
