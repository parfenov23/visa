# frozen_string_literal: true

# Сводка по приглашениям за период (по умолчанию — последние 15 дней) в сравнении
# с предыдущим периодом той же длины:
#   * количество заявок по гражданству (без повторных и аннулированных);
#   * постоянные клиенты по email — кто добавился и кто ушёл;
#   * пропавшие постоянные клиенты (давно не заказывали).
#
# Постоянный клиент — email, с которого не меньше REGULAR_MIN_ORDERS оплаченных
# заявок. Оплаченная заявка — статус Done; неоплаченные (In progress, Correction)
# и аннулированные (Duplicate, Cancelled) не считаются.
#
#   report = InvitationsReport.biweekly                 # 15 дней по вчера
#   report = InvitationsReport.new(from: Date.new(2026, 11, 16), to: Date.new(2026, 11, 30))
#   report.rows            # => [Row(code: "IN", title: "India", count: 40, prev_count: 31), ...]
#   report.regulars_added  # постоянные клиенты, заказавшие в этом периоде, но не в прошлом
#   report.regulars_gone   # заказывали в прошлом периоде, в этом — нет
#   report.lost_regulars   # молчат больше LOST_AFTER_DAYS дней
class InvitationsReport
  UNKNOWN_CODE = "—"

  # Сводка уходит раз в PERIOD_DAYS дней (дни отсчитываются от SCHEDULE_ANCHOR) и
  # охватывает PERIOD_DAYS дней по вчерашний день — периоды идут встык.
  PERIOD_DAYS = 15
  SCHEDULE_ANCHOR = Date.new(2026, 12, 1)

  PAID_STATUS = "done"
  REGULAR_MIN_ORDERS = 3
  LOST_AFTER_DAYS = 30
  LOST_LOOKBACK_DAYS = 180
  LIST_LIMIT = 50

  RegularClient = Struct.new(:email, :orders, :current, :previous, :last_at, :days_silent, :agency,
                             keyword_init: true)

  Row = Struct.new(:code, :title, :count, :prev_count, keyword_init: true) do
    def delta
      count - prev_count
    end

    def added?
      prev_count.zero? && count.positive?
    end

    def gone?
      count.zero? && prev_count.positive?
    end
  end

  attr_reader :from, :to, :prev_from, :prev_to

  # Последние PERIOD_DAYS дней по вчерашний день.
  def self.biweekly(today = Time.zone.today)
    to = today - 1
    new(from: to - (PERIOD_DAYS - 1), to: to)
  end

  # Пора ли отправлять сводку сегодня (раз в PERIOD_DAYS дней).
  def self.due?(today = Time.zone.today)
    ((today - SCHEDULE_ANCHOR).to_i % PERIOD_DAYS).zero?
  end

  def self.deliver_if_due(today = Time.zone.today)
    biweekly(today).deliver if due?(today)
  end

  # Сравнение — с предыдущим периодом той же длины, идущим сразу перед текущим
  # (16–30 ноября против 1–15 ноября).
  def initialize(from:, to:)
    @from = from.to_date
    @to   = to.to_date
    raise ArgumentError, "from (#{@from}) must not be after to (#{@to})" if @from > @to

    @prev_to   = @from - 1
    @prev_from = @prev_to - (days - 1)
  end

  def days
    (to - from).to_i + 1
  end

  def rows
    @rows ||= begin
      codes = (current_counts.keys | prev_counts.keys)
      codes.map do |code|
        Row.new(code: code, title: country_title(code),
                count: current_counts.fetch(code, 0), prev_count: prev_counts.fetch(code, 0))
      end.sort_by { |r| [-r.count, -r.prev_count, r.title.to_s] }
    end
  end

  # Страны текущего периода (топ по количеству).
  def top
    rows.select { |r| r.count.positive? }
  end

  # Постоянные клиенты, которые заказывали в этом периоде, но не в прошлом.
  def regulars_added
    regular_clients.select { |c| c.current.positive? && c.previous.zero? }
                   .sort_by { |c| [-c.current, -c.orders, c.email] }
  end

  # Постоянные клиенты, которые заказывали в прошлом периоде, а в этом — нет.
  def regulars_gone
    regular_clients.select { |c| c.previous.positive? && c.current.zero? }
                   .sort_by { |c| [-c.previous, -c.orders, c.email] }
  end

  # Постоянные клиенты, у которых последняя оплаченная заявка была больше
  # LOST_AFTER_DAYS (и не больше LOST_LOOKBACK_DAYS) дней назад. Крупные — сверху.
  def lost_regulars
    as_of = period_end
    regular_clients.select { |c| c.last_at < as_of - LOST_AFTER_DAYS.days && c.last_at >= as_of - LOST_LOOKBACK_DAYS.days }
                   .sort_by { |c| [-c.orders, -c.last_at.to_i] }
                   .first(LIST_LIMIT)
  end

  def total
    current_counts.values.sum
  end

  def prev_total
    prev_counts.values.sum
  end

  # Сумма заказов по валютам: { "usd" => 1234.0, "eur" => 99.9 }.
  def revenue
    @revenue ||= scope_for(from, to).group(:currency).sum(:price)
                                    .transform_keys { |c| c.to_s.downcase.presence || "?" }
                                    .reject { |_, sum| sum.to_f.zero? }
  end

  def period_label
    "#{from.strftime('%d.%m.%Y')} — #{to.strftime('%d.%m.%Y')}"
  end

  def prev_period_label
    "#{prev_from.strftime('%d.%m.%Y')} — #{prev_to.strftime('%d.%m.%Y')}"
  end

  def deliver
    ReportMailer.daily_summary(self).deliver_now
  end

  private

  def period_end
    to.in_time_zone.end_of_day
  end

  # Все постоянные клиенты на конец периода: email, число оплаченных заявок всего,
  # в текущем и прошлом периодах, дата последней.
  def regular_clients
    @regular_clients ||= begin
      cur  = [from.in_time_zone.beginning_of_day, period_end]
      prev = [prev_from.in_time_zone.beginning_of_day, prev_to.in_time_zone.end_of_day]
      sql = <<~SQL
        SELECT LOWER(TRIM(email)) AS email,
               COUNT(*) AS orders,
               COUNT(*) FILTER (WHERE created_at BETWEEN #{q(cur[0])} AND #{q(cur[1])}) AS current,
               COUNT(*) FILTER (WHERE created_at BETWEEN #{q(prev[0])} AND #{q(prev[1])}) AS previous,
               MAX(created_at) AS last_at,
               BOOL_OR(agency) AS agency
        FROM invitations
        WHERE status = #{Invitation.connection.quote(PAID_STATUS)}
          AND NULLIF(TRIM(email), '') IS NOT NULL
          AND created_at <= #{q(period_end)}
        GROUP BY LOWER(TRIM(email))
        HAVING COUNT(*) >= #{REGULAR_MIN_ORDERS}
      SQL
      Invitation.connection.select_all(sql).map do |r|
        last_at = Time.find_zone("UTC").parse(r["last_at"].to_s).in_time_zone
        RegularClient.new(email: r["email"], orders: r["orders"].to_i,
                          current: r["current"].to_i, previous: r["previous"].to_i,
                          last_at: last_at, days_silent: (to - last_at.to_date).to_i,
                          agency: ActiveModel::Type::Boolean.new.cast(r["agency"]) || false)
      end
    end
  end

  def q(time)
    Invitation.connection.quote(time.utc.strftime("%Y-%m-%d %H:%M:%S.%6N"))
  end

  def current_counts
    @current_counts ||= counts_for(from, to)
  end

  def prev_counts
    @prev_counts ||= counts_for(prev_from, prev_to)
  end

  def counts_for(day_from, day_to)
    scope_for(day_from, day_to)
      .group(Arel.sql("UPPER(COALESCE(NULLIF(TRIM(citizenship), ''), '#{UNKNOWN_CODE}'))"))
      .count
  end

  def scope_for(day_from, day_to)
    Invitation.active.where(created_at: day_from.in_time_zone.beginning_of_day..day_to.in_time_zone.end_of_day)
  end

  def country_title(code)
    return "Не указано" if code == UNKNOWN_CODE

    @titles ||= Country.unscoped.where("UPPER(code) IN (?)", current_counts.keys | prev_counts.keys)
                       .each_with_object({}) { |c, h| h[c.code.upcase] = c.title }
    @titles[code] || code
  end
end
