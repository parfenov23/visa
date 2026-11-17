namespace :invitations do
  # То же, что страница «Импорт заявок», без браузера. Данные туристов не печатает —
  # только итог и номера строк с ошибками.
  desc "Импорт списка из Excel/CSV: rails invitations:import FILE=list.xlsx [ARRIVAL=09.11.2026 DEPARTURE=15.11.2026 CITIES=MOSCOW PACKAGE=single_90 AGENCY=1 DRY_RUN=1]"
  task import: :environment do
    path = ENV.fetch("FILE")
    upload = Rack::Test::UploadedFile.new(path, nil, true, original_filename: File.basename(path))
    token = InvitationImport.store(upload)

    defaults = { 'arival_date' => ENV['ARRIVAL'], 'departure_date' => ENV['DEPARTURE'], 'cities' => ENV['CITIES'],
                 'citizenship' => ENV['CITIZENSHIP'], 'visa_obtain_place' => ENV['VISA_PLACE'], 'email' => ENV['EMAIL'] }.compact
    import = InvitationImport.new(token, defaults: defaults)
    rows = import.rows

    plan = rows.group_by { |r| r.errors.any? ? 'skip' : r.action }.transform_values(&:size)
    puts "Лист «#{import.sheet_name}», строк: #{rows.size}. Создать: #{plan['create'].to_i}, " \
         "дописать в существующие: #{plan['update'].to_i}, пропустить: #{plan['skip'].to_i}"
    rows.select { |r| r.errors.any? || r.warnings.any? }.each do |r|
      puts "  строка #{r.line}: #{(r.errors + r.warnings).join(', ')}"
    end

    if ENV['DRY_RUN'].present?
      puts "DRY_RUN — ничего не сохранено."
    else
      invitation = { 'package' => ENV['PACKAGE'], 'currency' => ENV['CURRENCY'], 'tariff' => ENV['TARIFF'],
                     'purpose' => ENV['PURPOSE'] || 'tourism', 'status' => ENV['STATUS'] || 'in_progress',
                     'agency' => ENV['AGENCY'] == '1' }.compact
      result = import.import!({}, invitation)
      puts "Создано: #{result[:created].size} (#{result[:created].map(&:id).join(', ')}), " \
           "дополнено: #{result[:updated].size} (#{result[:updated].map(&:id).join(', ')}), пропущено: #{result[:skipped]}"
      result[:failed].each { |line, msg| puts "  не сохранилась строка #{line}: #{msg}" }
    end
  ensure
    InvitationImport.discard(token) if token
  end
end
