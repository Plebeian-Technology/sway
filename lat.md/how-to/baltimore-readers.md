# Recover Baltimore bill text

The [[app/services/legislation/baltimore_readers.rb|reader importer]] fills gaps for numbered Baltimore ordinances with no saved text or PDF. Hearing requests and testimony stay separate.

1. Run `dip run bundle exec rake legislation:readers:missing` after [[fetch-bills-service-overview#Baltimore discovery during outages|catalog discovery]]. The task pairs each missing bill with the matter ID from its local metadata and prints public links.
2. On a machine with Chrome, the project dependencies and public Legistar access, run `LEGISTAR_ENABLED=true node scripts/baltimore-readers.mjs` from the repository root. The [[scripts/baltimore-readers.mjs|Playwright collector]] uses a fresh browser, checks each file number and saves the highest unambiguous reader. It skips existing PDFs and stops on HTTP errors. The setting applies only to that command.
3. If the site denies access, keep the reference number for support. When you can open a link yourself, save each official reader PDF under `tmp/baltimore-readers/` using the bill number as its name, such as `26-0270.pdf`. Check the number and reading on the first page.
4. Run `dip run bundle exec rake legislation:readers:import`. The importer checks the PDF signature, a 32 MiB size limit, the council bill number, reader heading and ordinance language. Review rejected files separately. Accepted text goes to the bill and its text artifact. Keep the original PDFs for reference.
5. Run the pipeline from section parsing through summary generation for the imported bills. Importing text leaves existing summaries and hearing coverage unchanged.
