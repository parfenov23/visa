require "test_helper"

class InvitationsReportTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper
  setup do
    Invitation.delete_all
    Country.unscoped.where(code: %w[IN NP CN]).delete_all
    Country.create!(code: "IN", title: "India")
    Country.create!(code: "NP", title: "Nepal")
    Country.create!(code: "CN", title: "China")
  end

  def invite(citizenship, at, status: "done", email: nil, agency: false)
    travel_to(at) do
      Invitation.create!(currency: "usd", tariff: "custom_20", package: "single",
                         citizenship: citizenship, status: status, email: email, agency: agency)
    end
  end

  test "biweekly report covers 15 days up to yesterday and compares with the 15 days before" do
    report = InvitationsReport.biweekly(Date.new(2026, 12, 1))

    assert_equal Date.new(2026, 11, 16), report.from
    assert_equal Date.new(2026, 11, 30), report.to
    assert_equal Date.new(2026, 11, 1), report.prev_from
    assert_equal Date.new(2026, 11, 15), report.prev_to
    assert_equal 15, report.days
  end

  test "report is due every 15 days and consecutive reports go back to back" do
    due = (Date.new(2026, 12, 1)..Date.new(2027, 1, 31)).select { |d| InvitationsReport.due?(d) }

    assert_equal [Date.new(2026, 12, 1), Date.new(2026, 12, 16), Date.new(2026, 12, 31),
                  Date.new(2027, 1, 15), Date.new(2027, 1, 30)], due
    due.each_cons(2) do |a, b|
      assert_equal InvitationsReport.biweekly(a).to + 1, InvitationsReport.biweekly(b).from
    end
  end

  test "deliver_if_due sends the email only on report days" do
    assert_emails(0) { InvitationsReport.deliver_if_due(Date.new(2026, 12, 2)) }
    assert_emails(1) { InvitationsReport.deliver_if_due(Date.new(2026, 12, 16)) }
  end

  test "counts by citizenship, compares with previous period, skips void invitations" do
    invite("IN", Time.zone.local(2026, 11, 16, 10))
    invite("IN", Time.zone.local(2026, 11, 20, 10))
    invite("in", Time.zone.local(2026, 11, 30, 23, 30))
    invite("NP", Time.zone.local(2026, 11, 30, 10))
    invite("IN", Time.zone.local(2026, 11, 21, 10), status: "duplicate")
    invite("IN", Time.zone.local(2026, 12, 1, 0, 5)) # уже после периода

    invite("IN", Time.zone.local(2026, 11, 3, 10))
    invite("CN", Time.zone.local(2026, 11, 4, 10))
    invite("CN", Time.zone.local(2026, 10, 30, 10)) # до прошлого периода

    report = InvitationsReport.new(from: Date.new(2026, 11, 16), to: Date.new(2026, 11, 30))

    assert_equal 4, report.total
    assert_equal 2, report.prev_total
    assert_equal [["India", 3, 1], ["Nepal", 1, 0], ["China", 0, 1]],
                 report.rows.map { |r| [r.title, r.count, r.prev_count] }
    assert_equal({ "usd" => 60.0 }, report.revenue)
  end

  test "regular clients added and gone are listed by email, counting only paid (done) orders" do
    day = ->(d) { Time.zone.local(2026, 11, d, 12) }
    # Постоянный: 2 оплаченные заявки в прошлом периоде + 1 в текущем.
    invite("IN", day.call(2), email: "both@example.com")
    invite("IN", day.call(5), email: "both@example.com")
    invite("IN", day.call(20), email: "Both@Example.com ")
    # Добавился: оплаченные только в текущем периоде (и раньше — в октябре).
    invite("IN", Time.zone.local(2026, 10, 1, 12), email: "back@agency.com", agency: true)
    invite("IN", Time.zone.local(2026, 10, 2, 12), email: "back@agency.com")
    invite("IN", day.call(25), email: "back@agency.com")
    # Ушёл: заказывал в прошлом периоде, в текущем — нет.
    3.times { |i| invite("CN", day.call(3 + i), email: "gone@example.com") }
    # Не постоянный: 3 заявки, но одна не оплачена и одна аннулирована.
    invite("IN", day.call(2), email: "unpaid@example.com")
    invite("IN", day.call(3), email: "unpaid@example.com", status: "in_progress")
    invite("IN", day.call(20), email: "unpaid@example.com", status: "cancelled")

    report = InvitationsReport.new(from: Date.new(2026, 11, 16), to: Date.new(2026, 11, 30))

    assert_equal ["back@agency.com"], report.regulars_added.map(&:email)
    assert report.regulars_added.first.agency
    assert_equal [1, 3], [report.regulars_added.first.current, report.regulars_added.first.orders]
    assert_equal ["gone@example.com"], report.regulars_gone.map(&:email)
    assert_equal 3, report.regulars_gone.first.previous

    body = ReportMailer.daily_summary(report).body.encoded
    assert_includes body, "back@agency.com"
    assert_includes body, "gone@example.com"
    assert_not_includes body, "unpaid@example.com"
  end

  test "summary email is rendered" do
    invite("IN", Time.zone.local(2026, 11, 20, 10))
    report = InvitationsReport.new(from: Date.new(2026, 11, 16), to: Date.new(2026, 11, 30))

    mail = ReportMailer.daily_summary(report)

    assert_includes mail.subject, "за 15 дн."
    assert_includes mail.subject, "16.11.2026"
    assert_includes mail.body.encoded, "India"
  end

  test "lost regulars: 3+ paid orders, then silent for more than 30 days" do
    regular = ->(email, *days, status: "done", agency: false) do
      days.each do |d|
        travel_to(Time.zone.local(2026, 11, 30, 12) - d.days) do
          Invitation.create!(currency: "usd", tariff: "default", package: "single", citizenship: "IN",
                             email: email, status: status, agency: agency)
        end
      end
    end
    regular.call("Lost@Agency.com", 40, 50, 60, 70, agency: true) # 4 заявки, молчит 40 дней
    regular.call("lost2@example.com", 35, 45, 55)                 # 3 заявки, молчит 35 дней
    regular.call("active@example.com", 5, 40, 60)                 # заказывал 5 дней назад
    regular.call("rare@example.com", 40, 200, 300)                # 3 оплаченные за всё время — тоже постоянный
    regular.call("unpaid@example.com", 40, 50, 60, status: "in_progress")
    regular.call("void@example.com", 40, 50, 60, status: "cancelled")
    regular.call("old@example.com", 200, 210, 220)                # молчит дольше 180 дней

    report = InvitationsReport.new(from: Date.new(2026, 11, 16), to: Date.new(2026, 11, 30))
    lost = report.lost_regulars

    assert_equal %w[lost@agency.com lost2@example.com rare@example.com], lost.map(&:email)
    assert_equal [4, 3, 3], lost.map(&:orders)
    assert_equal [40, 35, 40], lost.map(&:days_silent)
    assert lost.first.agency
  end
end
