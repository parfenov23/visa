# Импорт списка заявителей из Excel/CSV: загрузка файла → предпросмотр с
# сопоставлением колонок и общими данными группы → создание заявок.
# Параметры текущего импорта держим в сессии, чтобы данные туристов не
# попадали в URL.
ActiveAdmin.register_page "Invitation Import" do
  menu label: "Импорт заявок", priority: 9

  controller do
    helper_method :current_import, :import_settings, :import_error

    private

    def import_settings
      session[:invitation_import] ||= {}
    end

    def current_import
      return @current_import if defined?(@current_import)
      s = import_settings
      @current_import = s['token'] && InvitationImport.new(s['token'], sheet: s['sheet'], mapping: s['mapping'], defaults: s['defaults'])
    rescue InvitationImport::Error => e
      @import_error = e.message
      @current_import = nil
    end

    def import_error
      current_import
      @import_error
    end

    def import_params
      params.fetch(:import, {}).permit(:sheet, :package, :currency, :tariff, :purpose, :status, :agency,
                                       defaults: InvitationImport::DEFAULT_FIELDS, mapping: {}, rows: {})
    end

    def invitation_defaults
      s = import_settings['invitation'] || {}
      { 'package' => s['package'].presence, 'currency' => s['currency'].presence, 'tariff' => s['tariff'].presence,
        'purpose' => s['purpose'].presence || 'tourism', 'status' => s['status'].presence || 'in_progress',
        'agency' => s['agency'] == '1' }.compact
    end
  end

  page_action :preview, method: :post do
    p = import_params
    s = import_settings
    if params[:file].present?
      InvitationImport.discard(s['token']) if s['token']
      s.replace('token' => InvitationImport.store(params[:file]), 'filename' => params[:file].original_filename.to_s)
    end
    s['sheet'] = p[:sheet] if p[:sheet].present?
    s['defaults'] = p[:defaults].to_h if p[:defaults]
    # Колонки из нового листа угадываем заново.
    s['mapping'] = p[:mapping].to_h.reject { |_, v| v.blank? } if p[:mapping] && !params[:sheet_changed]
    s.delete('mapping') if params[:sheet_changed]
    s['invitation'] = p.slice(:package, :currency, :tariff, :purpose, :status, :agency).to_h if p.key?(:currency)
    redirect_to admin_invitation_import_path
  rescue InvitationImport::Error => e
    redirect_to admin_invitation_import_path, alert: e.message
  end

  page_action :run, method: :post do
    import = current_import
    return redirect_to(admin_invitation_import_path, alert: import_error || 'Сначала загрузите файл.') unless import

    result = import.import!(import_params[:rows].to_h, invitation_defaults)
    InvitationImport.discard(import.token)
    session.delete(:invitation_import)

    parts = ["Создано заявок: #{result[:created].size}"]
    parts << "дополнено существующих: #{result[:updated].size}" if result[:updated].any?
    parts << "пропущено строк: #{result[:skipped]}" if result[:skipped].positive?
    flash[:notice] = parts.join(', ') + '.'
    flash[:alert] = "Не сохранились строки: " + result[:failed].map { |line, msg| "№#{line} (#{msg})" }.join('; ') if result[:failed].any?

    ids = (result[:created] + result[:updated]).map(&:id)
    redirect_to ids.any? ? admin_invitations_path(q: { id_in: ids }) : admin_invitations_path
  end

  page_action :reset, method: :post do
    InvitationImport.discard(import_settings['token']) if import_settings['token']
    session.delete(:invitation_import)
    redirect_to admin_invitation_import_path
  end

  content title: "Импорт заявок из Excel" do
    render partial: "admin/invitation_imports/index",
           locals: { import: current_import, settings: import_settings, error: import_error }
  end
end
