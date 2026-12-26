# Sway

<p align="center">
    <img alt="Sway" width="33%" src="public/images/Sway3.png">
</p>

## [Remember in November](https://sway.vote)

Sway helps you influence legislation between elections and remember how your representatives voted when you go to the polls. It's free, open source and ad-free.

**Understand. Influence. Remember.**

- **Understand** a bill by reading its summary, checking the original text and seeing where organizations stand.
- **Influence** your representatives before they vote. Vote For or Against the bill on Sway, then email your representatives to ask them to vote with you.
- **Remember** how often you agreed. Compare your votes with each representative's record for a single term or across terms. An abstention or missing vote doesn't count as a disagreement.

[Try Sway](https://sway.vote) · [Account and privacy](#account-and-privacy) · [Coverage and data sources](#coverage-and-data-sources) · [Contribute](#participating) · [Run locally](#development) · [Get help](#getting-help)

## Account and privacy

You can read bills and preview the Bill of the Month without an account. **Casting a vote adds it to Sway's tally. Emailing your representatives is a separate choice.** Once Sway records your vote, you can't change it. Your representatives cast their own votes in the legislature.

### What does Sway need to know about me?

**Do I need to give my name or email to vote?** No. Registration uses a U.S. phone number that can receive SMS, a passkey and a home address. To send email through Sway, you also need a name and a verified email address. The [message](app/services/legislator_email_text.rb) includes your name, address when available and your vote if you've cast one. If you told Sway you're registered to vote, the message says so. Sway shares your verified email address so your representatives can reply directly to you.

**How does Sway limit duplicate votes?** Twilio verifies access to a phone number by text. Sway keeps the number and allows one account per number. This limits duplicate accounts, though one person can have several numbers. You sign in with a passkey. SMS alerts are optional.

**Does Sway keep my address after finding my district?** Yes. Sway keeps the address and available coordinates so it can retry lookups and update representative assignments. Address search and geocoding can send address details to Nominatim or Google. District lookup can send coordinates to Open States and the U.S. Census Bureau. A district match tells Sway which district contains the address. Residency and voter registration are self-reported.

**Can Sway connect my votes to me?** Yes. To enforce one vote per account per bill, Sway needs to know whether you've already voted on that bill. It also keeps [how you voted](app/models/user_vote.rb) with your account so you can see your history and [agreement with representatives](lat.md/explanation/scores-and-agreement.md) across devices.

**What can other readers see?** Sway shows [rounded percentages](lat.md/explanation/voter-privacy-threshold.md) for votes For and Against a bill across a jurisdiction or within a district. It hides the split when fewer than ten people in that group voted or everyone voted the same way. It also withholds district results when showing them could reveal how a small group outside those districts voted.

**What happens if I choose a vote before signing in?** On the web, Sway receives the choice and saves it in an encrypted browser cookie for up to 24 hours. Signing in or finishing registration can cast that vote automatically. Mobile preview keeps the choice in memory and asks you to submit it after sign-in. [How preview voting works](lat.md/explanation/low-friction-voting.md#web-and-mobile-preview-destinations)

**What else is linked to my account?** Sway stores the organizations you follow, notification preferences and recent sign-in IP addresses. It also tracks sign-up steps and referrals using a visitor identifier that can be linked to your account. On the web, a [sign-up analytics event](app/frontend/components/bill/hooks/useCastUserVote.ts) can store the bill ID and your vote (For or Against) with your Sway account. Sway keeps these sign-up events internally and uses no third-party analytics service for them. The admin sign-up dashboard shows aggregate statistics.

**Can I delete my account?** Yes. Use **Delete Account** in your profile on the web or in the mobile app. Deleting your account removes your saved votes and agreement history. Sway also [checks daily for deactivated numbers](app/jobs/on_deactivated_phone_delete_user_job.rb) and deletes matching accounts.

[Privacy policy](https://sway.vote/privacy) · [SMS terms](https://sway.vote/sms) · [How Sway encrypts personal details](lat.md/explanation/personal-detail-encryption.md)

## Coverage and data sources

The [jurisdiction settings](config/sway_locales) specify where Sway gets bills, votes and lists of representatives. Coverage varies by jurisdiction.

| Jurisdiction | Legislation and votes | Representatives |
| --- | --- | --- |
| [Baltimore City](config/sway_locales/baltimore-maryland-united_states.yml) | Legistar | Locally maintained roster |
| [Annapolis](config/sway_locales/annapolis-maryland-united_states.yml) | Legistar for bills, manually entered votes | Locally maintained roster |
| [Maryland](config/sway_locales/maryland-maryland-united_states.yml) | Maryland General Assembly | Open States |
| [U.S. Congress](config/sway_locales/congress-congress-united_states.yml) | Congress.gov | Congress.gov |

## Participating

You can help research a Bill of the Month, check a summary against the bill text, collect representative data, improve the design or write documentation. You can also [support Sway on Patreon](https://patreon.com/sway_vote).

See the [contributing guide](CONTRIBUTING.md) for the host tools and pull request process. For changes larger than a small fix, [open an issue](https://github.com/Plebeian-Technology/sway/issues) first.

### Adding a jurisdiction

Start with the [locale onboarding guide](lat.md/how-to/add-a-sway-locale.md) and [provider requirements](lat.md/reference/locale-extension.md). Sway currently matches addresses to U.S. cities, states and congressional districts.

A proposal should identify sources for legislation, votes, district boundaries and representatives, plus someone who can maintain the data and select a Bill of the Month. For a city, see the [configuration template](config/sway_locales/locale.example.yml), [Baltimore roster](db/seeds/data/united_states/maryland/baltimore/legislators.json) and [district boundaries](storage/geojson/baltimore-maryland-united_states.geojson). Flag artwork is optional.

## How Sway is built

Ruby on Rails serves React pages through [Inertia.js](https://inertia-rails.dev). The [Expo React Native app](mobile/README.md) for iOS and Android uses the same Rails backend through [JSON endpoints](config/routes.rb). SQLite stores application data, Solid Queue runs background jobs and Action Cable sends score updates.

The [legislation pipeline](app/services/legislation) runs in Rails. It writes downloaded bills, hearing PDFs and law text to a local `legislation/` directory.

## Development

Rails and SQLite run in Docker through [dip](https://github.com/bibendi/dip). Some tests, linters and type checks run on the host. Install Docker with Compose, dip, [mkcert](https://github.com/FiloSottile/mkcert) and the [contributor tools](CONTRIBUTING.md#contributor-host-toolchain).

### First-time setup

From the repository root, prepare local configuration. These commands preserve existing files. The development scripts require a local master key. A newly generated key cannot decrypt the repository's encrypted credentials.

```sh
test -f config/master.key || (umask 077 && openssl rand -hex 16 > config/master.key)
test -f deploy/config/sway.env || cp deploy/config/sway.env.example deploy/config/sway.env
test -f .env.development || cp .env.development.example .env.development
test -f .env.test || cp .env.test.example .env.test
test -f .env.preview || cp .env.preview.example .env.preview
```

Keep the placeholder deployment values for local use. In each environment file, fill in the required settings. Generate a separate `API_KEY_HMAC_SECRET_KEY` for each environment with `openssl rand -hex 32`. Keep these files out of Git.

- Leave `SKIP_PHONE_VERIFICATION=1` in development to test registration without sending an SMS. Use test data, including a U.S. phone number in a valid format. You'll still need a passkey and an address.
- `GOOGLE_MAPS_API_KEY` enables Google geocoding and address search fallback. `OPEN_STATES_API_KEY` lets registration look up Maryland representatives. `CONGRESS_GOV_API_KEY` enables Congress.gov data requests.

**Provisioning drops and recreates the development, test and preview databases.** Run it for a new installation or an intentional rebuild. It also builds images, generates local TLS certificates and seeds jurisdictions and legislators. Bills are optional.

```sh
dip provision
```

### Running Sway

```sh
dip run dev
```

Open [https://localhost:3333](https://localhost:3333). Keep port 3333 free for Caddy. The stack includes Rails, Vite, background workers and a local error collector. After changing a job or code it calls, let active work finish and run `dip compose restart jobs`.

The databases live in the `sway_storage` Docker volume. Run Rails through dip so it sees the same files as the web server.

```sh
dip run rails c
dip run rails db:migrate
dip run bundle exec rake -T sway
```

### Seeding bills and resetting the database

The Baltimore bill pipeline fetches legislation and hearing documents, then asks a local llama.cpp server for summaries. In a separate terminal on the host, start `llama-server` on an address Docker can reach. The default endpoint from Docker is `http://host.docker.internal:8888/v1`.

```sh
llama-server -m /path/to/model.gguf --host 0.0.0.0 --port 8888
```

```sh
dip run rails db:seed:bills
```

For the full sequence, use `dip run rails seed`. It runs the base seeds, seeds bills, recomputes scores and checks registration for each jurisdiction. Seed milestones appear in the terminal. For details, see `log/development.log`.

**`dip run rails db:reset` erases local accounts and votes.** It reloads the base seeds without running the bill pipeline. Register a fresh passkey after a reset.

### Optional Cloudflare Tunnel

For a public HTTPS hostname during device testing, route your tunnel to `https://caddy:3333` and enable **No TLS Verify** for that origin so Cloudflare accepts Caddy's local certificate. Save the token in the ignored `config/cloudflared.key` file or export `CLOUDFLARED_DEV_TOKEN`. Start with `dip run dev-mobile` so passkeys use the tunnel hostname. For browser access through the tunnel, set the browser host and port so frontend assets load from the same HTTPS address.

```sh
export DEV_TUNNEL_HOST=sway-dev.example.com
SWAY_DEV_BROWSER_HOST="$DEV_TUNNEL_HOST" SWAY_DEV_BROWSER_PORT=443 dip run dev-mobile
```

Without a token the stack skips the tunnel. See the [mobile setup guide](mobile/README.md) for device configuration.

### Testing

```sh
dip run verify                         # Combined host and Docker checks
dip run rspec                          # Full Rails suite, including a Vite test build
dip run bundle exec rspec spec/models/ # Focused Rails specs
dip run vitest                         # Web tests
pnpm --dir mobile test                 # Mobile tests
```

`dip run verify` and `dip run rspec` take no arguments. The [verification script](scripts/dip/verify.sh) writes results to `tmp/verify/summary.json`. The [contributing guide](CONTRIBUTING.md) lists individual lint and type checks.

## Operations

Production uses Docker and Kamal. See the [operations guide](docs/operations.md) for recurring tasks and recovery, the [secret store guide](lat.md/how-to/use-your-own-secret-store.md) for deployment credentials and the [job schedule](config/recurring.yml) for automated refreshes.

## Getting help

- [Open an issue](https://github.com/Plebeian-Technology/sway/issues) for a bug, feature request or question, or email [github@sway.vote](mailto:github@sway.vote).
- Follow [@Sway_Vote](https://x.com/Sway_Vote) for updates.
- Report security problems privately to [security@sway.vote](mailto:security@sway.vote). See the [security policy](SECURITY.md).

## Copyright / License

Copyright 2026 Plebeian Technologies, Inc.

Licensed under the GNU Affero General Public License, Version 3.0 (or later).
You may not use this work except in compliance with the License.
You may obtain a copy of the License in the [LICENSE](LICENSE) file or [from GNU](https://www.gnu.org/licenses/agpl-3.0.en.html).

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.

Plebeian Technologies, Inc. is a 501(c)(3) not-for-profit corporation.
