# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

Russvisa — a Ruby on Rails 7.0.3.1 application (Ruby 3.1.3) for Russian tourist visa invitations. It handles order submission, PDF generation (WickedPDF), email notifications, and admin management (ActiveAdmin).

## Common Commands

```bash
# Development (Docker-based)
docker compose -f compose.development.yml up

# Or run directly with Overmind/Foreman
overmind start -f Procfile_dev

# Rails server
bundle exec rails s -p 3000 -b 0.0.0.0

# Database
bundle exec rails db:migrate
bundle exec rails db:seed

# Tests (minitest)
bundle exec rails test                    # all tests
bundle exec rails test test/models/       # model tests only
bundle exec rails test test/models/invitation_test.rb  # single file

# Assets
bundle exec rails assets:precompile

# Console
bundle exec rails console

# Deploy (Capistrano + Docker)
bundle exec cap production deploy
```

## Architecture

- **Core model:** `Invitation` — visa application with multi-currency (EUR/USD) pricing across multiple tariff tiers. Pricing constants are defined as hashes in the model. Price, accommodation, and meals are set via `before_create` callback.
- **PDF generation:** `InvitationsController#show` renders PDF via WickedPDF with Base64-embedded images (seals, logos). Supports both HTML and PDF format responses.
- **Email flow:** Dual notification on order creation — one to the applicant, one to admin (`SMTP_TO_EMAIL`). Silent rescue on email failures.
- **Bot protection:** Cloudflare Turnstile verification on form submission in `InvitationsController#create`.
- **Admin panel:** ActiveAdmin at dynamic path (`ENV['ADMIN_URL']`, default `/admin`). Devise authentication for admin users.
- **Pricing helper:** `ApplicationHelper#all_price_items` generates pricing tiers used in the landing page views.
- **Extra services:** `ServiceRequest` model (kinds: insurance / train / vip / tour_program) with kind-specific fields in jsonb `details` (store_accessor), VIP manager checklist in jsonb `checklist`, passport/visa copies via ActiveStorage. Public pages `/insurance`, `/train-tickets`, `/airport-transfer` (`ServiceRequestsController`, views in `app/views/service_requests`), one POST `/service_requests` with `kind`. `?ref=<invitation verify_token>` prefills name/citizenship/dates and links the invitation. Insurance: USD 2/day by default (IN/NP 1.35), 1–180 days; VIP: USD 220; tour program: USD 20 (all overridable per citizenship); train: price set by manager. Emails: `ServiceRequestMailer` (client confirmation + admin notification with attachments). Admin: "Доп. услуги".
- **Report (every 15 days):** `InvitationsReport` (app/services) — last 15 days up to yesterday vs the previous 15 days: invitations by citizenship (void statuses excluded) and regular clients by email — added / gone / lost (>30 days silent). Regular client = email with ≥3 paid orders; paid = status `done` only. Emailed by `ReportMailer` (`REPORT_TO_EMAIL`, fallback `SMTP_TO_EMAIL`) when `InvitationsReport.due?` (every 15 days from `SCHEDULE_ANCHOR`); ActiveAdmin page "Сводка по заявкам" shows any period.
- **Scheduler:** `bin/scheduler` runs `Scheduler` (app/services/scheduler.rb) as the `scheduler` service in `compose.production.yml`; daily jobs are deduplicated via Redis keys. Manual run: `bundle exec rails reports:biweekly`.
- **Client emails after Done:** admin ticks offers in the invitation form (`Invitation::OFFERS`: insurance / vip / train enabled; hotel / sim / registration / invitation_change reserved with `enabled: false`). `OffersDelivery` (scheduler, every minute) sends one `OffersMailer.offers` email 5 minutes after `done_at` with only the ticked, not yet sent blocks (`offers_sent`); agencies are skipped; `UPSELL_EMAILS_ENABLED=off` disables auto-sending; admin button "Отправить предложения сейчас". `ArrivalReminder` (daily 10:00) sends `ReminderMailer.arrival_reminder` 3 days before `arival_date` (`ARRIVAL_REMINDER_DAYS`). Links in emails use `SITE_URL` (fallback `RAILS_SERVICE_HOST`) with `?ref=<verify_token>`.
- **Geo pricing:** `GeoCountry` (app/services) looks up visitor country from `storage/geo/country_ranges.csv` (India/Nepal ranges extracted from the free DB-IP country lite DB; refreshed monthly by the scheduler or `rails geo:update`). `HomeController#index` switches visitors from India to tariff `custom_20` when no `tariff`/`currency` is in the URL; disable with `INDIA_GEO_PRICES=off`. The site is not behind the Cloudflare proxy, so `CF-IPCountry` is not available.
- **Country data:** `Country` model (table `countries`, admin "Countries") — citizenship list for forms.
- **Prices by citizenship:** `Country#package_prices` / `#service_prices` (jsonb, USD; admin "Countries"). Invitation package price applies on the base tariff only (`Invitation#apply_country_price`, wins over the India tariff; the form switches prices via `data-country-prices`). Service prices: `ServiceRequest.insurance_rate` / `.vip_price` / `.tour_program_price` (fallback: constants). Insurance also has age coefficients (`INSURANCE_AGE_COEFFICIENTS`, age on the trip start date; birth date required).
- **Tour program:** `ServiceRequest` kind `tour_program` (page `/tour-program`, order form in a modal; number of order or invitation required). Offer email `OffersMailer.tour_program` is sent by the admin button on a done invitation (marked in `offers_sent`).
- **Agency by email:** a new invitation becomes `agency` if any invitation with the same email is marked as agency.

## Key Configuration

- **Database:** PostgreSQL, configured in `config/database.yml` (Docker host `pg:2345` in dev, `DATABASE_URL` in prod)
- **Timezone:** UTC+3 (Moscow)
- **Environment variables:** `.env` file — contains admin URL, Turnstile keys, SMTP credentials
- **Deployment:** Capistrano orchestrates Docker build/push, migration, and container restart on production (`/home/visa`)
- **Secrets:** `config/credentials.yml.enc` with `master.key`