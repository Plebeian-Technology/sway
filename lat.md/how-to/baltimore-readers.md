# Recover Baltimore bill text

The [[app/services/legislation/baltimore_readers.rb|reader importer]] fills gaps for numbered Baltimore ordinances with no saved text or PDF. Hearing requests and testimony stay separate.

1. After [[fetch-bills-service-overview#Baltimore discovery during outages|catalog discovery]], run `pnpm run legislation:readers` from the repository root on a desktop with Chrome, project dependencies and Docker. This local command lists missing bills with a matching matter ID in local metadata, opens Chrome and imports the downloaded readers. It enables Legistar only for the browser command.
2. Leave the window open until the command finishes. The [[scripts/baltimore-readers.mjs|Playwright collector]] uses a fresh session, checks the File # field and selects the highest unambiguous reader in Attachments. Chrome downloads same-origin PDFs in that session. Existing files in `tmp/baltimore-readers/` are skipped.
3. If access is denied, keep the reference number for support. Rerun the command once access returns. If the collector reports unresolved bills, run `dip run bundle exec rake legislation:readers:import` to import the successful downloads separately.
4. Review rejected PDFs before moving them out of the download directory for a fresh attempt. The importer checks the PDF signature, a 32 MiB limit, the first page for a matching bill number and reader heading, and the text for ordinance language. Accepted text goes to the bill and its text artifact. Keep the original PDFs for reference.
5. Run the pipeline from section parsing through summary generation for the imported bills. Importing text leaves existing summaries and hearing coverage unchanged.
