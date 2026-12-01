ActiveAdmin.register Country do
  menu label: 'Countries (цены по гражданству)'

  permit_params :code, :title, :title_ru, :flag, :position,
                *Country::PRICE_PACKAGES.keys.map { |k| :"price_#{k}" },
                *Country::PRICE_SERVICES.keys.map { |k| :"service_#{k}" }

  config.sort_order = 'position_asc'

  # Русские названия — лямбдой, id — вторым аргументом (см. service_requests.rb).
  scope(-> { 'Все' }, :all, default: true)
  scope(-> { 'С индивидуальными ценами' }, :custom_prices) do |countries|
    countries.where.not(package_prices: {}).or(countries.where.not(service_prices: {}))
  end

  filter :code
  filter :title
  filter :title_ru

  # "single 15 · double 20" — для списка.
  price_summary = lambda do |prices, labels|
    prices.to_h.map { |key, value| "#{labels[key] || key}: $#{format('%.2f', value).sub(/\.00\z/, '')}" }.join(' · ')
  end

  index do
    selectable_column
    id_column
    column :position
    column :flag
    column :code
    column :title
    column :title_ru
    column('Цены приглашений, USD') { |c| price_summary.call(c.package_prices, Country::PRICE_PACKAGES) }
    column('Цены доп. услуг, USD') { |c| price_summary.call(c.service_prices, Country::PRICE_SERVICES) }
    actions
  end

  form do |f|
    f.semantic_errors(*f.object.errors.attribute_names)

    f.inputs 'Country' do
      f.input :code, hint: 'ISO-like 3-letter code, e.g. RUS'
      f.input :title, label: 'Title (EN)'
      f.input :title_ru, label: 'Title (RU)'
      f.input :flag, hint: 'Emoji flag, e.g. 🇷🇺'
      f.input :position
    end

    f.inputs 'Цены приглашений для граждан страны, USD' do
      para 'Пустое поле — стандартная цена. Действует на сайте на основном тарифе (не на акционных и агентских ссылках): ' \
           'клиент сразу видит цену в долларах после выбора гражданства, заявка оформляется в USD. ' \
           'Цена, заданная здесь, важнее индийских цен.', class: 'country-prices-hint'
      Country::PRICE_PACKAGES.each do |key, label|
        default = Invitation.tariff_price(currency: :usd, tariff: :default)&.dig(key.to_sym, :price)
        f.input :"price_#{key}", label: label, required: false,
                input_html: { inputmode: 'decimal', value: f.object.public_send(:"price_#{key}") },
                hint: ("Стандартная: $#{ServiceRequest.money(default)}" if default)
      end
    end

    f.inputs 'Цены доп. услуг для граждан страны, USD' do
      defaults = {
        'insurance_per_day' => ServiceRequest::INSURANCE_RATES.fetch(f.object.code.to_s.upcase, ServiceRequest::INSURANCE_DEFAULT_RATE),
        'vip'               => ServiceRequest::VIP_PRICE,
        'tour_program'      => ServiceRequest::TOUR_PROGRAM_PRICE
      }
      Country::PRICE_SERVICES.each do |key, label|
        f.input :"service_#{key}", label: label, required: false,
                input_html: { inputmode: 'decimal', value: f.object.public_send(:"service_#{key}") },
                hint: "Стандартная: $#{ServiceRequest.money(defaults[key])}#{' (к ней применяются возрастные коэффициенты)' if key == 'insurance_per_day'}"
      end
    end

    f.actions
  end

  show do
    attributes_table do
      row :id
      row :position
      row :code
      row :title
      row :title_ru
      row :flag
      row :created_at
      row :updated_at
    end

    panel 'Индивидуальные цены, USD' do
      if resource.custom_prices?
        table_for(Country::PRICE_PACKAGES.merge(Country::PRICE_SERVICES).to_a) do
          column('Позиция') { |(_, label)| label }
          column('Цена') do |(key, _)|
            value = resource.package_price(key) || resource.service_price(key)
            value ? "$#{format('%.2f', value).sub(/\.00\z/, '')}" : '— стандартная'
          end
        end
      else
        para 'Не заданы — действуют стандартные цены.'
      end
    end
  end
end
