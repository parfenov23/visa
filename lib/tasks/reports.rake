namespace :reports do
  desc "Отправить сводку по приглашениям за последние 15 дней (по вчера), как письмо по расписанию"
  task biweekly: :environment do
    report = InvitationsReport.biweekly
    report.deliver
    puts "Сводка за #{report.period_label} отправлена: #{report.total} заявок"
  end

  # Старое имя задачи — для совместимости.
  task daily: :biweekly

  desc "Показать сводку в консоли: rails reports:show FROM=2026-11-16 TO=2026-11-30"
  task show: :environment do
    default = InvitationsReport.biweekly(Time.zone.today + 1)
    from = ENV["FROM"].present? ? Date.parse(ENV["FROM"]) : default.from
    to   = ENV["TO"].present? ? Date.parse(ENV["TO"]) : default.to
    report = InvitationsReport.new(from: from, to: to)

    puts "Период #{report.period_label} (сравнение с #{report.prev_period_label}), всего #{report.total} (было #{report.prev_total})"
    report.rows.each do |r|
      puts format("%-30s %5d %5d %+5d", r.title, r.count, r.prev_count, r.delta)
    end
    puts "Добавились (постоянные): #{report.regulars_added.map(&:email).join(', ')}" if report.regulars_added.any?
    puts "Ушли (постоянные): #{report.regulars_gone.map(&:email).join(', ')}" if report.regulars_gone.any?
  end
end
