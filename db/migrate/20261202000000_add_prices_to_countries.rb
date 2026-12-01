# Индивидуальные цены по гражданству (USD), задаются в админке «Countries»:
#   package_prices — цены приглашений по пакетам: { "single" => 15, "double" => 20, ... }
#   service_prices — цены доп. услуг: { "insurance_per_day" => 1.35, "vip" => 200, "tour_program" => 20 }
# Пустое значение — стандартная цена. Индия и Непал получают свою ставку страховки
# 1.35 USD/день (раньше была зашита в коде), чтобы её было видно и можно было менять.
class AddPricesToCountries < ActiveRecord::Migration[7.0]
  class MigrationCountry < ActiveRecord::Base
    self.table_name = 'countries'
  end

  def up
    add_column :countries, :package_prices, :jsonb, null: false, default: {}
    add_column :countries, :service_prices, :jsonb, null: false, default: {}

    MigrationCountry.reset_column_information
    MigrationCountry.where(code: %w[IND NPL]).find_each do |country|
      country.update_columns(service_prices: { 'insurance_per_day' => 1.35 })
    end
  end

  def down
    remove_column :countries, :service_prices
    remove_column :countries, :package_prices
  end
end
