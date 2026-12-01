# Заявка на доп. услугу: страховка, ЖД билеты или VIP-встреча в аэропорту.
#
# Общие поля — колонками (ФИО, email, гражданство, паспорт, даты, цена),
# поля конкретной услуги — в jsonb `details` (через store_accessor),
# чек-лист менеджера для VIP-встречи — в jsonb `checklist`.
class ServiceRequest < ApplicationRecord
  KINDS = {
    'insurance' => 'Страховка',
    'train'     => 'ЖД билеты',
    'vip'          => 'VIP-встреча в аэропорту',
    'tour_program' => 'Программа тура'
  }.freeze

  STATUSES = {
    'new'         => 'Новая',
    'in_progress' => 'В работе',
    'done'        => 'Выполнена',
    'cancelled'   => 'Отменена'
  }.freeze

  STATUS_COLORS = {
    'new'         => '#2563eb',
    'in_progress' => '#d97706',
    'done'        => '#1f9d55',
    'cancelled'   => '#6b7280'
  }.freeze

  # --- Страховка ---------------------------------------------------------
  # Ставка в сутки (USD) по гражданству; для остальных стран — DEFAULT.
  # Коды гражданства в базе (Country.code) — трёхбуквенные (IND, NPL);
  # двухбуквенные (IN, NP — как у GeoCountry) оставлены как синонимы.
  INSURANCE_RATES = { 'IND' => 1.35, 'NPL' => 1.35, 'IN' => 1.35, 'NP' => 1.35 }.freeze
  INSURANCE_DEFAULT_RATE = 2.0
  INSURANCE_MAX_DAYS = 180
  INSURANCE_SUM_INSURED = 35_000
  # Возрастные коэффициенты к ставке: возраст (полных лет на дату начала
  # поездки) => множитель. Диапазоны включительные.
  INSURANCE_AGE_COEFFICIENTS = [
    [0..7,    2.5],
    [8..69,   1.0],
    [70..79,  2.5],
    [80..150, 8.0]
  ].freeze
  INSURANCE_MAX_AGE = 120

  # --- ЖД билеты -----------------------------------------------------------
  SEAT_CLASSES = {
    'seated' => 'Seated',
    'coupe'  => 'Compartment (4-berth)',
    'sv'     => 'First class SV (2-berth)'
  }.freeze

  DEPARTURE_TIMES = {
    'morning' => 'Morning (06:00–12:00)',
    'day'     => 'Afternoon (12:00–18:00)',
    'evening' => 'Evening (18:00–24:00)',
    'night'   => 'Night (00:00–06:00)',
    'any'     => 'Any time'
  }.freeze

  MAX_PASSENGERS = 10

  # --- VIP-встреча -------------------------------------------------------
  VIP_PRICE = 220
  # --- Программа тура (маршрут по дням на бланке компании) -----------------
  TOUR_PROGRAM_PRICE = 20
  VIP_CHECKLIST = {
    'docs_checked'     => 'Документы проверены (приглашение = виза)',
    'fsb_letter_ready' => 'Письмо для погранслужбы ФСБ подготовлено',
    'greeter_assigned' => 'Встречающий назначен',
    'manager_assigned' => 'Дежурный менеджер назначен'
  }.freeze

  # --- Файлы ---------------------------------------------------------------
  ALLOWED_CONTENT_TYPES = %w[image/jpeg image/png image/webp image/heic image/heif application/pdf].freeze
  MAX_FILE_SIZE = 10.megabytes

  belongs_to :invitation, optional: true

  has_one_attached :passport_copy
  has_one_attached :visa_copy

  store_accessor :details,
                 :from_city, :to_city, :departure_time, :seat_class, :passengers, # ЖД
                 :arrival_time, :flight_number, :hotel_address, :invitation_ref,  # VIP
                 :surname, :given_name, :middle_name, # ФИО по частям, как на основной форме
                 :birth_date # страховка: ISO-дата "yyyy-mm-dd"

  store_accessor :checklist, *VIP_CHECKLIST.keys

  # Чек-лист приходит из админки строками "0"/"1" — читаем как boolean.
  VIP_CHECKLIST.each_key do |key|
    define_method(key) { ActiveModel::Type::Boolean.new.cast(super()) || false }
    define_method("#{key}?") { public_send(key) }
  end

  before_validation :normalize_fields
  before_validation :assign_price, on: :create

  validates :kind,   inclusion: { in: KINDS.keys }
  validates :status, inclusion: { in: STATUSES.keys }
  validates :email,  presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validate  :attachments_are_valid

  with_options if: :insurance? do
    validates :citizenship, :date_from, :date_to, presence: true
    validate :insurance_period_is_valid
    validate :insurance_person_given
    validate :insurance_birth_date_is_valid
  end

  with_options if: :train? do
    validates :from_city, :to_city, :date_from, :seat_class, presence: true
    validates :seat_class, inclusion: { in: SEAT_CLASSES.keys }, allow_blank: true
    validates :departure_time, inclusion: { in: DEPARTURE_TIMES.keys }, allow_blank: true
  end

  with_options if: :vip? do
    validates :date_from, :arrival_time, :flight_number, :hotel_address, presence: true
    validate :vip_name_given
  end

  # Программа тура: клиент указывает номер заявки или номер приглашения.
  validate :tour_program_ref_given, if: :tour_program?

  # Один колбэк на ЖД и VIP: повторный `validate :same_method` с другим if:
  # заменяет предыдущий, и проверка для ЖД молча пропадала.
  validate :passengers_in_range, :passport_copy_attached, if: -> { train? || vip? }

  validate :trip_date_not_in_past, on: :create

  scope :recent, -> { order(created_at: :desc) }

  KINDS.each_key do |k|
    define_method("#{k}?") { kind == k }
  end

  # Ставка страховки за сутки: цена страны из админки (Countries), иначе
  # INSURANCE_RATES, иначе стандартная. country: — уже загруженная страна
  # (чтобы список стран в форме не делал запрос на каждую).
  def self.insurance_rate(citizenship, country: :lookup)
    country = Country.for_citizenship(citizenship) if country == :lookup
    country&.service_price('insurance_per_day') ||
      INSURANCE_RATES.fetch(citizenship.to_s.strip.upcase, INSURANCE_DEFAULT_RATE)
  end

  # Сумма для показа: 220.0 → "220", 29.5 → "29.50".
  def self.money(value)
    return nil if value.nil?

    format('%.2f', value).sub(/\.00\z/, '')
  end

  def self.vip_price(citizenship)
    Country.service_price_for(citizenship, 'vip') || VIP_PRICE
  end

  def self.tour_program_price(citizenship)
    Country.service_price_for(citizenship, 'tour_program') || TOUR_PROGRAM_PRICE
  end

  # Полных лет на дату (день рождения в этот день уже считается).
  def self.age_on(birth_date, date)
    return nil if birth_date.blank? || date.blank?

    age = date.year - birth_date.year
    age -= 1 if date.month < birth_date.month || (date.month == birth_date.month && date.day < birth_date.day)
    age
  end

  def self.insurance_age_coefficient(age)
    return 1.0 if age.nil?

    INSURANCE_AGE_COEFFICIENTS.find { |range, _| range.cover?(age) }&.last || INSURANCE_AGE_COEFFICIENTS.last.last
  end

  def birth_date_value
    Date.iso8601(birth_date.to_s)
  rescue ArgumentError
    nil
  end

  # Возраст застрахованного на дату начала поездки.
  def insured_age
    self.class.age_on(birth_date_value, date_from)
  end

  def insurance_age_coefficient
    self.class.insurance_age_coefficient(insured_age)
  end

  # Ставка в сутки с учётом возраста.
  def insurance_daily_rate
    (self.class.insurance_rate(citizenship) * insurance_age_coefficient).round(2)
  end

  # Количество суток страховки: обе даты включительно.
  def insurance_days
    return nil if date_from.blank? || date_to.blank?

    (date_to - date_from).to_i + 1
  end

  def kind_title
    KINDS[kind] || kind
  end

  def status_title
    STATUSES[status] || status
  end

  def citizenship_title
    return nil if citizenship.blank?

    Country.find_by_code(citizenship)&.title || citizenship
  end

  def seat_class_title
    SEAT_CLASSES[seat_class] || seat_class
  end

  def departure_time_title
    DEPARTURE_TIMES[departure_time] || departure_time
  end

  def price_label
    return nil if price.blank?

    "#{format('%.2f', price).sub(/\.00\z/, '')} #{currency.to_s.upcase}"
  end

  # Текстовые строки заявки для писем и админки: [[подпись, значение], ...].
  def summary_lines
    lines = [['Service', kind_title_en]]
    lines << ['Full name', full_name] if full_name.present?
    lines << ['Citizenship', citizenship_title] if citizenship.present?
    lines << ['Passport number', passport_number] if passport_number.present?

    case kind
    when 'insurance'
      lines << ['Insurance period', "#{fmt(date_from)} — #{fmt(date_to)} (#{insurance_days} days)"]
      lines << ['Date of birth', fmt(birth_date_value)] if birth_date_value
      lines << ['Daily rate', insurance_rate_text]
    when 'train'
      lines << ['Route', "#{from_city} → #{to_city}"]
      lines << ['Travel date', fmt(date_from)]
      lines << ['Preferred departure', departure_time_title] if departure_time.present?
      lines << ['Class', seat_class_title]
      lines << ['Passengers', passengers]
    when 'vip'
      lines << ['Arrival', "#{fmt(date_from)} #{arrival_time}"]
      lines << ['Flight', flight_number]
      lines << ['Hotel / address in Moscow', hotel_address]
      lines << ['Passengers', passengers]
      lines << ['Invitation number', invitation_ref] if invitation_ref.present?
    when 'tour_program'
      lines << ['Order / invitation number', invitation_ref]
    end

    lines << ['Phone / WhatsApp / Telegram', phone] if phone.present?
    lines << ['Email', email]
    lines << ['Price', price_label] if price.present?
    lines << ['Comments', comments] if comments.present?
    lines
  end

  # Письма клиенту (подтверждение) и администратору (новая заявка).
  # Ошибки почты не должны ломать отправку формы — только логируем.
  def notify!
    ServiceRequestMailer.client_confirmation(self).deliver_now
    ServiceRequestMailer.admin_notification(self).deliver_now
  rescue StandardError => e
    Rails.logger.error("ServiceRequest##{id} notify failed: #{e.class}: #{e.message}")
  end

  # "USD 2" или с возрастным коэффициентом: "USD 2 × 2.5 (age 75) = USD 5".
  def insurance_rate_text
    base = self.class.insurance_rate(citizenship)
    coef = insurance_age_coefficient
    return "USD #{self.class.money(base)}" if coef == 1.0

    "USD #{self.class.money(base)} × #{num(coef)} (age #{insured_age}) = USD #{self.class.money(insurance_daily_rate)}"
  end

  def kind_title_en
    { 'insurance' => 'Medical insurance for Russia',
      'train'     => 'Train tickets',
      'vip'       => 'VIP Meet-and-Greet & Border Support (Moscow)',
      'tour_program' => 'Tour program (daily travel itinerary)' }[kind] || kind
  end

  def self.ransackable_attributes(_auth_object = nil)
    %w[id kind status full_name email phone citizenship passport_number date_from date_to price
       currency comments manager_notes invitation_id created_at updated_at]
  end

  def self.ransackable_associations(_auth_object = nil)
    %w[invitation]
  end

  private

  def fmt(date)
    date&.strftime('%d.%m.%Y')
  end

  def num(value)
    format('%.2f', value).sub(/\.?0+\z/, '')
  end

  def normalize_fields
    self.email       = email.to_s.strip.downcase.presence
    self.citizenship = citizenship.to_s.strip.upcase.presence
    self.passport_number = passport_number.to_s.strip.presence
    self.surname     = surname.to_s.squish.presence if surname
    self.given_name  = given_name.to_s.squish.presence if given_name
    self.middle_name = middle_name.to_s.squish.presence if middle_name
    self.birth_date  = birth_date_value&.iso8601 || birth_date.to_s.strip.presence if birth_date
    # На сайте ФИО вводят по частям, а full_name (админка, письма, фильтр)
    # собирается из них. Только при создании: дальше full_name правят в админке.
    if new_record? && name_parts.any?
      self.full_name = name_parts.join(' ')
    end
    self.full_name   = full_name.to_s.squish.presence
    self.passengers  = passengers.to_s.strip.presence if passengers
    self.passengers  = '1' if (train? || vip?) && passengers.blank?
    self.invitation_ref = invitation_ref.to_s.strip.presence if invitation_ref
  end

  def assign_price
    case kind
    when 'insurance'
      days = insurance_days
      self.price = (days * insurance_daily_rate).round(2) if days&.positive?
    when 'vip'
      self.price = self.class.vip_price(citizenship.presence || invitation&.citizenship)
    when 'tour_program'
      self.price = self.class.tour_program_price(citizenship.presence || invitation&.citizenship)
    else
      self.price = nil # ЖД: цену менеджер сообщает в переписке
    end
    self.currency = 'usd'
  end

  def insurance_period_is_valid
    return if date_from.blank? || date_to.blank?

    if date_to < date_from || !insurance_days.between?(1, INSURANCE_MAX_DAYS)
      errors.add(:base, "Insurance period must be from 1 to #{INSURANCE_MAX_DAYS} days")
    end
  end

  # Либо данные паспорта заполнены, либо приложена копия паспорта.
  def insurance_person_given
    return if passport_copy.attached?
    return if full_name.present? && passport_number.present?

    errors.add(:base, 'Please fill in your surname and passport number, or attach a copy of your passport')
  end

  def insurance_birth_date_is_valid
    if birth_date.blank?
      errors.add(:birth_date, "can't be blank")
    elsif birth_date_value.nil?
      errors.add(:birth_date, 'is not a valid date')
    elsif birth_date_value > Time.zone.today
      errors.add(:birth_date, "can't be in the future")
    elsif (insured_age || 0) > INSURANCE_MAX_AGE
      errors.add(:birth_date, 'is not a valid date')
    end
  end

  def tour_program_ref_given
    errors.add(:base, 'Please enter your Order Number or Invitation Number') if invitation_ref.blank?
  end

  def vip_name_given
    errors.add(:surname, "can't be blank") if full_name.blank?
  end

  def name_parts
    [surname, given_name, middle_name].map { |part| part.to_s.squish }.reject(&:empty?)
  end

  def passport_copy_attached
    errors.add(:passport_copy, 'is required') unless passport_copy.attached?
  end

  def passengers_in_range
    n = Integer(passengers.to_s, exception: false)
    errors.add(:passengers, "must be from 1 to #{MAX_PASSENGERS}") unless n&.between?(1, MAX_PASSENGERS)
  end

  def trip_date_not_in_past
    return if date_from.blank?

    errors.add(:date_from, "can't be in the past") if date_from < Time.zone.today
  end

  def attachments_are_valid
    { passport_copy: passport_copy, visa_copy: visa_copy }.each do |name, file|
      next unless file.attached?

      blob = file.blob
      unless ALLOWED_CONTENT_TYPES.include?(blob.content_type)
        errors.add(name, 'must be a JPG, PNG, HEIC or PDF file')
      end
      errors.add(name, 'must be smaller than 10 MB') if blob.byte_size > MAX_FILE_SIZE
    end
  end
end
