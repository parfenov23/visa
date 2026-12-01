# Сводка по приглашениям: гражданства и постоянные клиенты за период в сравнении
# с предыдущим периодом той же длины. Раз в 15 дней сводка приходит на почту.
ActiveAdmin.register_page "Reports" do
  menu priority: 2, label: "Сводка по заявкам"

  controller do
    helper_method :current_report

    private

    def report_date_param(key, default)
      Date.parse(params[key].to_s)
    rescue ArgumentError
      default
    end

    def current_report
      today   = Time.zone.today
      default = InvitationsReport.biweekly(today + 1) # последние 15 дней по сегодня
      from = report_date_param(:from, default.from)
      to   = report_date_param(:to, default.to)
      from, to = to, from if from > to
      InvitationsReport.new(from: from, to: to)
    end
  end

  page_action :send_email, method: :post do
    report = InvitationsReport.biweekly
    report.deliver
    redirect_to admin_reports_path, notice: "Сводка за #{report.period_label} отправлена на почту."
  rescue StandardError => e
    redirect_to admin_reports_path, alert: "Не удалось отправить сводку: #{e.message}"
  end

  action_item :send_email do
    link_to "Отправить сводку за 15 дней на почту", admin_reports_send_email_path, method: :post,
            data: { confirm: "Отправить на почту сводку за последние 15 дней (по вчера)?" }
  end

  content title: "Сводка по заявкам" do
    render partial: "admin/reports/index", locals: { report: current_report }
  end
end
