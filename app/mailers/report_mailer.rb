class ReportMailer < ApplicationMailer
  # Сводка по приглашениям для администратора (раз в 15 дней).
  # Получатель: REPORT_TO_EMAIL (можно несколько через запятую), иначе SMTP_TO_EMAIL.
  def daily_summary(report)
    @report = report
    recipients = (ENV['REPORT_TO_EMAIL'].presence || ENV['SMTP_TO_EMAIL']).to_s.split(',').map(&:strip).reject(&:empty?)
    mail(to: recipients,
         subject: "Сводка по приглашениям за #{report.days} дн. #{report.period_label}: #{report.total} шт.")
  end
end
