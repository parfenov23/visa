class Country < ApplicationRecord
  # Индивидуальные цены по гражданству, все в USD. Пустое значение — стандартная цена.
  # Пакеты приглашений (ключи — как в Invitation.tariff_price_table):
  PRICE_PACKAGES = {
    'single'    => 'Однократная 30 дней',
    'single_90' => 'Однократная 90 дней',
    'double'    => 'Двукратная 90 дней',
    'multi'     => 'Многократная 180 дней',
    'multi_usa' => 'Многократная 3 года (только США)'
  }.freeze

  # Доп. услуги с фиксированной ценой (ЖД билеты считает менеджер — их здесь нет).
  PRICE_SERVICES = {
    'insurance_per_day' => 'Страховка, за день',
    'vip'               => 'VIP-встреча в аэропорту',
    'tour_program'      => 'Программа тура'
  }.freeze

  store_accessor :package_prices, *PRICE_PACKAGES.keys, prefix: :price
  store_accessor :service_prices, *PRICE_SERVICES.keys, prefix: :service

  validates :code, presence: true, uniqueness: { case_sensitive: false }
  validates :title, presence: true
  validate :prices_are_positive_numbers

  before_validation :upcase_code
  before_validation :normalize_prices

  # Страна по коду гражданства (регистр не важен).
  def self.for_citizenship(code)
    return nil if code.blank?

    find_by_code(code.to_s.strip)
  end

  # Индивидуальная цена пакета приглашения для гражданства или nil.
  def self.package_price_for(citizenship, package)
    for_citizenship(citizenship)&.package_price(package)
  end

  # Индивидуальная цена доп. услуги для гражданства или nil.
  def self.service_price_for(citizenship, service)
    for_citizenship(citizenship)&.service_price(service)
  end

  # { "CHN" => { "single" => 15.0, ... }, ... } — страны с индивидуальными ценами
  # приглашений (для подмены цен в форме заявки при выборе гражданства).
  def self.package_prices_index
    unscoped.where.not(package_prices: {}).each_with_object({}) do |country, index|
      index[country.code.upcase] = country.package_prices.transform_values(&:to_f)
    end
  end

  def package_price(package)
    price_value(package_prices, package)
  end

  def service_price(service)
    price_value(service_prices, service)
  end

  def custom_prices?
    package_prices.present? || service_prices.present?
  end

  default_scope { order(:position, :title) }

  def self.ransackable_attributes(auth_object = nil)
    %w[id code title title_ru flag position created_at updated_at]
  end

  def self.ransackable_associations(auth_object = nil)
    []
  end

  def self.find_by_code(code)
    where('UPPER(code) = ?', code.to_s.upcase).first
  end

  def display_title
    "#{flag} #{title}".strip
  end

  private

  def upcase_code
    self.code = code.to_s.strip.upcase if code.present?
  end

  def price_value(prices, key)
    value = prices.to_h[key.to_s]
    value.present? ? value.to_f : nil
  end

  # Из формы приходят строки: "" — убрать цену, "15" / "15,5" — число.
  # Нечисловое значение оставляем как есть, чтобы показать ошибку.
  def normalize_prices
    self.package_prices = clean_prices(package_prices, PRICE_PACKAGES)
    self.service_prices = clean_prices(service_prices, PRICE_SERVICES)
  end

  def clean_prices(prices, allowed)
    prices.to_h.slice(*allowed.keys).each_with_object({}) do |(key, value), result|
      raw = value.to_s.strip.tr(',', '.')
      next if raw.empty?

      number = Float(raw, exception: false)
      result[key] = number ? number.round(2) : raw
    end
  end

  def prices_are_positive_numbers
    [[package_prices, PRICE_PACKAGES], [service_prices, PRICE_SERVICES]].each do |prices, labels|
      prices.to_h.each do |key, value|
        next if value.is_a?(Numeric) && value.positive?

        errors.add(:base, "#{labels[key] || key}: цена должна быть положительным числом")
      end
    end
  end
end