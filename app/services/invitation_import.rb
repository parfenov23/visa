require 'roo'
require 'roo-xls'

# Импорт списка заявителей из Excel/CSV (списки от агентств приходят в разном
# виде). Строку заголовков и назначение колонок угадываем по названиям, админ
# может поправить сопоставление на странице предпросмотра. Общие для группы
# данные (даты поездки, пакет и т.п.) задаются на форме и подставляются, если
# в файле их нет.
class InvitationImport
  EXTENSIONS = %w[xlsx xlsm xls ods csv].freeze
  STORAGE = Rails.root.join('tmp', 'imports')
  HEADER_SCAN_ROWS = 30

  # Поле заявки => [подпись, варианты названия колонки].
  FIELDS = {
    'surname'           => ['Фамилия',            ['surname', 'last name', 'lastname', 'family name', 'sur name', 'фамилия']],
    'name'              => ['Имя',                ['name', 'first name', 'firstname', 'given name', 'given names', 'forename', 'имя']],
    'middlename'        => ['Отчество / 2-е имя', ['middle name', 'middlename', 'second name', 'patronymic', 'отчество']],
    'full_name'         => ['ФИО одной колонкой', ['full name', 'fullname', 'applicant', 'applicant name', 'passenger', 'passenger name',
                                                   'name surname', 'surname name', 'name of applicant', 'фио', 'ф и о', 'фамилия имя', 'фамилия имя отчество']],
    'sex'               => ['Пол',                ['sex', 'gender', 'пол']],
    'citizenship'       => ['Гражданство',        ['citizenship', 'nationality', 'national', 'country', 'гражданство', 'страна']],
    'birthDate'         => ['Дата рождения',      ['date of birth', 'birth date', 'birthdate', 'dob', 'd o b', 'birthday', 'born', 'дата рождения', 'д р']],
    'passport'          => ['Паспорт',            ['passport', 'passport no', 'passport number', 'passport num', 'pp no', 'ppt no', 'document number',
                                                   'document no', 'паспорт', 'номер паспорта', 'серия и номер паспорта']],
    'arival_date'       => ['Дата въезда',        ['arrival', 'arrival date', 'date of arrival', 'entry', 'entry date', 'date of entry', 'check in',
                                                   'дата въезда', 'дата прибытия', 'въезд', 'прибытие']],
    'departure_date'    => ['Дата выезда',        ['departure', 'departure date', 'date of departure', 'exit', 'exit date', 'date of exit', 'check out',
                                                   'дата выезда', 'дата отъезда', 'выезд', 'отъезд']],
    'cities'            => ['Города',             ['cities', 'city', 'cities to visit', 'places to visit', 'itinerary', 'route', 'города', 'город', 'маршрут']],
    'visa_obtain_place' => ['Место получения визы', ['visa place', 'place of visa', 'visa obtain place', 'consulate', 'embassy', 'visa center',
                                                     'место получения визы', 'консульство']],
    'hotels'            => ['Гостиницы',          ['hotel', 'hotels', 'accommodation', 'гостиница', 'отель']],
    'email'             => ['Email',              ['email', 'e mail', 'mail', 'почта', 'электронная почта']]
  }.freeze

  # Общие поля группы, которые можно задать на форме вместо колонки в файле.
  DEFAULT_FIELDS = %w[arival_date departure_date cities visa_obtain_place hotels email citizenship].freeze

  # Пустые значения в списках: "-", "N/A" и т.п.
  BLANK_VALUES = ['-', '--', '—', '–', 'n/a', 'na', 'nil', 'none', 'null', 'нет', '.'].freeze

  MALE   = %w[m male man mr м муж мужской мужчина 1].freeze
  FEMALE = %w[f female woman w mrs ms miss ж жен женский женщина 0].freeze

  # Гражданства, которые не выводятся из названия страны отрезанием окончания.
  DEMONYMS = {
    'american' => 'United States', 'usa' => 'United States', 'us' => 'United States',
    'british' => 'United Kingdom', 'uk' => 'United Kingdom', 'english' => 'United Kingdom',
    'french' => 'France', 'dutch' => 'Netherlands', 'swiss' => 'Switzerland', 'filipino' => 'Philippines',
    'thai' => 'Thailand', 'turkish' => 'Turkey', 'emirati' => 'United Arab Emirates', 'uae' => 'United Arab Emirates',
    'vietnamese' => 'Vietnam', 'lao' => 'Laos', 'burmese' => 'Myanmar', 'korean' => 'South Korea',
    'nepalese' => 'Nepal', 'sri lankan' => 'Sri Lanka', 'srilankan' => 'Sri Lanka', 'irish' => 'Ireland',
    'spanish' => 'Spain', 'danish' => 'Denmark', 'swedish' => 'Sweden', 'finnish' => 'Finland', 'polish' => 'Poland',
    'greek' => 'Greece', 'cypriot' => 'Cyprus', 'saudi' => 'Saudi Arabia', 'omani' => 'Oman', 'kuwaiti' => 'Kuwait',
    'qatari' => 'Qatar', 'bahraini' => 'Bahrain', 'yemeni' => 'Yemen', 'iraqi' => 'Iraq', 'afghan' => 'Afghanistan',
    'kyrgyz' => 'Kyrgyzstan', 'kazakh' => 'Kazakhstan', 'uzbek' => 'Uzbekistan', 'tajik' => 'Tajikistan',
    'turkmen' => 'Turkmenistan', 'chinese' => 'China', 'japanese' => 'Japan', 'portuguese' => 'Portugal',
    'congolese' => 'Congo', 'sudanese' => 'Sudan', 'senegalese' => 'Senegal', 'ivorian' => "Cote d'Ivoire"
  }.freeze

  Row = Struct.new(:line, :attrs, :warnings, :errors, :match, :action, keyword_init: true)

  class Error < StandardError; end

  attr_reader :token, :sheet_name, :header_index, :headers, :mapping, :defaults

  # Сохраняет загруженный файл во временную папку и возвращает токен.
  def self.store(upload)
    ext = File.extname(upload.original_filename.to_s).delete('.').downcase
    raise Error, "Формат .#{ext} не поддерживается. Нужен #{EXTENSIONS.join(', ')}." unless EXTENSIONS.include?(ext)

    FileUtils.mkdir_p(STORAGE)
    Dir.glob(STORAGE.join('*')).each { |f| File.delete(f) if File.mtime(f) < 1.day.ago }
    token = "#{SecureRandom.hex(16)}.#{ext}"
    FileUtils.cp(upload.path, STORAGE.join(token))
    to_utf8(STORAGE.join(token)) if ext == 'csv'
    token
  end

  # CSV из русского Excel бывает в Windows-1251 и с BOM.
  def self.to_utf8(path)
    text = File.binread(path).delete_prefix("\xEF\xBB\xBF".b)
    text = text.dup.force_encoding('UTF-8')
    text = text.force_encoding('Windows-1251').encode('UTF-8') unless text.valid_encoding?
    File.write(path, text)
  end

  # Разделитель CSV: русский Excel сохраняет через «;».
  def self.csv_separator(path)
    sample = File.foreach(path).first(5).join
    [',', ';', "\t"].max_by { |sep| sample.count(sep) }
  end

  def self.discard(token)
    path = path_for(token)
    File.delete(path) if path && File.exist?(path)
  end

  def self.path_for(token)
    return nil unless token.to_s.match?(/\A\h{32}\.(#{EXTENSIONS.join('|')})\z/)
    STORAGE.join(token)
  end

  # sheet — имя листа (nil — лист, где лучше всего нашлись заголовки);
  # mapping — {индекс колонки => поле} (nil — угадать по заголовкам);
  # defaults — общие значения группы (даты поездки, пакет, тариф…).
  def initialize(token, sheet: nil, mapping: nil, defaults: {})
    @token = token
    path = self.class.path_for(token)
    raise Error, 'Файл не найден — загрузите его ещё раз.' unless path && File.exist?(path)

    ext = File.extname(token).delete('.').to_sym
    options = ext == :csv ? { csv_options: { col_sep: self.class.csv_separator(path) } } : {}
    @book = Roo::Spreadsheet.open(path.to_s, extension: ext, **options)
    @defaults = defaults.to_h.transform_keys(&:to_s)
    @sheet_name = @book.sheets.include?(sheet) ? sheet : best_sheet
    @table = read_sheet(@sheet_name)
    @header_index = detect_header_row(@table)
    @headers = @header_index ? @table[@header_index].map { |c| cell_text(c) } : []
    @mapping = mapping ? clean_mapping(mapping) : guess_mapping(@headers)
  rescue Error
    raise
  rescue StandardError => e
    raise Error, "Не удалось прочитать файл: #{e.message}"
  end

  def sheets
    @book.sheets
  end

  def column_count
    @table.map(&:size).max.to_i
  end

  # Первые строки листа как есть — для показа админу.
  def raw_preview(limit = 5)
    start = @header_index ? @header_index + 1 : 0
    @table[start, limit] || []
  end

  def rows
    @rows ||= build_rows
  end

  # Создаёт/дополняет заявки. selected — {номер строки => 'create'|'update'|'skip'}.
  # Возвращает {created: [...], updated: [...], skipped: n, failed: [[line, msg]]}.
  def import!(selected = {}, invitation_defaults = {})
    result = { created: [], updated: [], skipped: 0, failed: [] }
    rows.each do |row|
      action = selected.fetch(row.line.to_s, row.action).to_s
      action = 'skip' if row.errors.any?
      case action
      when 'create'
        inv = Invitation.new(invitation_defaults.merge(row.attrs))
        inv.save ? result[:created] << inv : result[:failed] << [row.line, inv.errors.full_messages.to_sentence]
      when 'update'
        inv = row.match
        next result[:skipped] += 1 unless inv

        blanks = row.attrs.select { |k, v| v.present? && inv[k].blank? }
        inv.update(blanks) ? result[:updated] << inv : result[:failed] << [row.line, inv.errors.full_messages.to_sentence]
      else
        result[:skipped] += 1
      end
    end
    result
  end

  # --- Разбор значений --------------------------------------------------------

  def self.normalize_header(value)
    value.to_s.downcase.tr('ё', 'е').gsub(/[^a-zа-я0-9]+/, ' ').strip
  end

  def self.blank_value?(value)
    value.nil? || BLANK_VALUES.include?(value.to_s.strip.downcase) || value.to_s.strip.empty?
  end

  # Дата в "dd.mm.yyyy" из Date, числа Excel или строки в свободном формате.
  # past: true — для дат рождения двузначный год считаем прошлым веком при необходимости.
  def self.parse_date(value, past: false)
    case value
    when Date, Time, DateTime then return value.to_date.strftime('%d.%m.%Y')
    when Numeric
      return (Date.new(1899, 12, 30) + value.to_i).strftime('%d.%m.%Y') if value.between?(1000, 80_000)
    end

    text = value.to_s.strip
    return nil if text.empty?

    if (iso = text.match(/\A(\d{4})-(\d{1,2})-(\d{1,2})(?:[ T].*)?\z/))
      return build_date(iso[3], iso[2], iso[1])
    end

    parts = text.split(%r{[./\-\s,]+})
    if parts.size == 3 && parts.all? { |p| p.match?(/\A\d+\z/) }
      day, month, year = parts
      day, year = year, day if day.length == 4
      if year.length == 2
        y = year.to_i + 2000
        y -= 100 if past ? y > Date.current.year : false
        year = y.to_s
      end
      # 12/31/1999 — американский порядок месяц/день.
      day, month = month, day if month.to_i > 12 && day.to_i <= 12
      return build_date(day, month, year)
    end

    Date.parse(text).strftime('%d.%m.%Y')
  rescue ArgumentError, RangeError
    nil
  end

  def self.build_date(day, month, year)
    Date.new(year.to_i, month.to_i, day.to_i).strftime('%d.%m.%Y')
  rescue ArgumentError
    nil
  end

  # '1' — мужской, '0' — женский (как в форме), nil — не распознан.
  def self.parse_sex(value)
    v = value.to_s.strip.downcase.delete('.')
    return '1' if MALE.include?(v)
    return '0' if FEMALE.include?(v)
    nil
  end

  # Код страны из кода / названия (en/ru) / прилагательного (INDIAN → IND).
  def self.parse_citizenship(value, countries = Country.unscoped.to_a)
    text = value.to_s.strip
    return nil if text.empty?

    key = normalize_header(text)
    by_code = countries.find { |c| c.code.casecmp?(text) }
    return by_code.code if by_code

    title = ->(c) { [normalize_header(c.title), normalize_header(c.title_ru)] }
    exact = countries.find { |c| title.(c).include?(key) }
    return exact.code if exact

    if (name = DEMONYMS[key])
      found = countries.find { |c| normalize_header(c.title) == normalize_header(name) }
      return found.code if found
    end

    %w[ian ese ish an i n].each do |suffix|
      next unless key.end_with?(suffix)
      stem = key.delete_suffix(suffix)
      next if stem.length < 4
      found = countries.find { |c| normalize_header(c.title).start_with?(stem) }
      return found.code if found
    end
    nil
  end

  private

  def read_sheet(name)
    sheet = @book.sheet(name)
    return [] unless sheet.first_row

    (sheet.first_row..sheet.last_row).map do |r|
      (1..sheet.last_column).map { |c| sheet.cell(r, c) }
    end
  end

  def best_sheet
    @book.sheets.max_by { |name| header_score(read_sheet(name)) }
  end

  def header_score(table)
    table.first(HEADER_SCAN_ROWS).map { |row| guess_mapping(row.map { |c| cell_text(c) }).size }.max.to_i
  end

  # Строка, в которой узнаётся больше всего названий колонок (минимум две).
  def detect_header_row(table)
    scored = table.first(HEADER_SCAN_ROWS).each_with_index.map do |row, i|
      [guess_mapping(row.map { |c| cell_text(c) }).size, i]
    end
    best = scored.max_by { |score, i| [score, -i] }
    best && best[0] >= 2 ? best[1] : nil
  end

  # Сначала точные совпадения названий, затем по вхождению (длинный вариант важнее:
  # "Middle name" — отчество, а не имя).
  def guess_mapping(headers)
    normalized = headers.map { |h| self.class.normalize_header(h) }
    mapping = {}
    FIELDS.each do |field, (_, synonyms)|
      idx = normalized.each_index.find { |i| !mapping.key?(i) && synonyms.include?(normalized[i]) }
      mapping[idx] = field if idx
    end
    normalized.each_with_index do |h, i|
      next if mapping.key?(i) || h.empty?
      candidates = FIELDS.flat_map do |field, (_, synonyms)|
        next [] if mapping.value?(field)
        synonyms.select { |s| " #{h} ".include?(" #{s} ") }.map { |s| [s.length, field] }
      end
      mapping[i] = candidates.max[1] if candidates.any?
    end
    mapping
  end

  def clean_mapping(mapping)
    mapping.to_h.each_with_object({}) do |(idx, field), acc|
      acc[idx.to_i] = field.to_s if FIELDS.key?(field.to_s) && !acc.value?(field.to_s)
    end
  end

  def cell_text(cell)
    case cell
    when nil then ''
    when Float then cell == cell.floor ? cell.to_i.to_s : cell.to_s
    when Date, Time, DateTime then cell.to_date.strftime('%d.%m.%Y')
    else cell.to_s.strip
    end
  end

  def build_rows
    countries = Country.unscoped.to_a
    start = @header_index ? @header_index + 1 : 0
    header_keys = @headers.map { |h| self.class.normalize_header(h) }

    @table.each_with_index.filter_map do |cells, i|
      next if i < start
      next if cells.all? { |c| self.class.blank_value?(c) }
      next if cells.map { |c| self.class.normalize_header(cell_text(c)) } == header_keys # повтор заголовка

      build_row(i + 1, cells, countries)
    end.select { |row| row.attrs.values_at('surname', 'name', 'passport').any?(&:present?) }
  end

  def build_row(line, cells, countries)
    attrs = {}
    warnings = []
    errors = []
    raw = ->(field) { (idx = @mapping.key(field)) ? cells[idx] : nil }

    @mapping.each_value do |field|
      value = raw.(field)
      next if self.class.blank_value?(value)
      attrs[field] = value
    end

    if attrs.key?('full_name')
      parts = cell_text(attrs.delete('full_name')).split(/\s+/)
      attrs['surname'] ||= parts.shift
      attrs['name'] ||= parts.join(' ').presence
    end

    %w[surname name middlename passport cities visa_obtain_place hotels email].each do |f|
      attrs[f] = cell_text(attrs[f]).gsub(/\s+/, ' ').strip if attrs.key?(f)
    end
    %w[surname name middlename passport].each { |f| attrs[f] = attrs[f].upcase if attrs[f] }
    attrs['passport'] = attrs['passport'].delete(' ') if attrs['passport']
    attrs['email'] = attrs['email'].downcase if attrs['email']

    if attrs.key?('sex')
      parsed = self.class.parse_sex(cell_text(attrs['sex']))
      warnings << "пол «#{cell_text(attrs['sex'])}» не распознан" unless parsed
      attrs['sex'] = parsed
    end

    %w[birthDate arival_date departure_date].each do |f|
      next unless attrs.key?(f)
      parsed = self.class.parse_date(attrs[f], past: f == 'birthDate')
      warnings << "дата «#{cell_text(attrs[f])}» не распознана" unless parsed
      attrs[f] = parsed || cell_text(attrs[f])
    end

    DEFAULT_FIELDS.each do |f|
      next if attrs[f].present? || @defaults[f].blank?
      attrs[f] = f.end_with?('date') ? (self.class.parse_date(@defaults[f]) || @defaults[f]) : @defaults[f]
    end

    if attrs['citizenship'].present?
      code = self.class.parse_citizenship(cell_text(attrs['citizenship']), countries)
      warnings << "гражданство «#{attrs['citizenship']}» не найдено в справочнике стран" unless code
      attrs['citizenship'] = code || cell_text(attrs['citizenship']).upcase
    end

    attrs.compact!
    errors << 'нет имени и фамилии' if attrs['surname'].blank? && attrs['name'].blank?
    warnings << 'нет номера паспорта' if attrs['passport'].blank?
    warnings << 'нет даты рождения' if attrs['birthDate'].blank?
    warnings << 'нет дат поездки' if attrs['arival_date'].blank? || attrs['departure_date'].blank?

    match, action = find_existing(attrs)
    Row.new(line: line, attrs: attrs, warnings: warnings, errors: errors, match: match, action: action)
  end

  # Заявка с тем же паспортом — дубль (пропускаем); тот же человек без паспорта —
  # дописываем недостающее в неё; иначе создаём новую.
  def find_existing(attrs)
    if attrs['passport'].present?
      same = Invitation.active.where('UPPER(passport) = ?', attrs['passport']).order(id: :desc).first
      return [same, 'skip'] if same
    end

    if attrs['birthDate'].present?
      scope = Invitation.active.where(birthDate: attrs['birthDate'])
                        .where("COALESCE(passport, '') = ''")
                        .where('UPPER(COALESCE(name, \'\')) = ?', attrs['name'].to_s)
                        .where('UPPER(COALESCE(surname, \'\')) = ?', attrs['surname'].to_s)
      same = scope.order(id: :desc).first
      return [same, 'update'] if same
    end

    [nil, 'create']
  end
end
