require "test_helper"

class CountryPricesTest < ActiveSupport::TestCase
  setup do
    Country.unscoped.where(code: %w[CHN IND EGY]).delete_all
    @china = Country.create!(code: "CHN", title: "China")
    @india = Country.create!(code: "IND", title: "India")
  end

  def invitation(attrs = {})
    Invitation.create!({ currency: "eur", tariff: "default", package: "single", citizenship: "CHN" }.merge(attrs))
  end

  test "prices from the admin form are cleaned: blanks removed, commas accepted, unknown keys dropped" do
    @china.update!(price_single: "15", price_double: "", price_multi: "29,5", service_vip: " 200 ")
    @china.reload
    assert_equal({ "single" => 15.0, "multi" => 29.5 }, @china.package_prices)
    assert_equal({ "vip" => 200.0 }, @china.service_prices)
    assert_equal 15.0, @china.package_price(:single)
    assert_nil @china.package_price(:double)

    @china.package_prices = { "single" => "abc", "bogus" => "5" }
    assert_not @china.valid?
    assert_equal({ "single" => "abc" }, @china.package_prices)

    assert_not Country.new(code: "EGY", title: "Egypt", price_single: "-3").valid?
  end

  test "invitation uses the citizenship price in USD on the base tariff only" do
    @china.update!(price_single: "15")

    custom = invitation
    assert_equal ["usd", 15.0, "default"], [custom.currency, custom.price.to_f, custom.tariff]

    # Пакет без индивидуальной цены — стандартный тариф.
    standard = invitation(package: "double")
    assert_equal ["eur", 14.99], [standard.currency, standard.price.to_f]

    # Акционный тариф не трогаем.
    sale = invitation(currency: "usd", tariff: "sale_10")
    assert_equal 10.0, sale.price.to_f

    # Цена, введённая вручную, важнее.
    assert_equal 5.0, invitation(price: 5).price.to_f
  end

  test "citizenship price wins over the Indian tariff" do
    assert_equal ["custom_20", 15.0], invitation(citizenship: "IND").then { |i| [i.tariff, i.price.to_f] }

    @india.update!(price_single: "11")
    inv = invitation(citizenship: "IND")
    assert_equal ["default", "usd", 11.0], [inv.tariff, inv.currency, inv.price.to_f]
  end

  test "service prices by citizenship with defaults" do
    assert_equal 2.0, ServiceRequest.insurance_rate("CHN")
    assert_equal 220, ServiceRequest.vip_price("CHN")
    assert_equal 20, ServiceRequest.tour_program_price("CHN")
    assert_equal 20, ServiceRequest.tour_program_price(nil)

    @china.update!(service_insurance_per_day: "3", service_vip: "250", service_tour_program: "25")
    assert_equal 3.0, ServiceRequest.insurance_rate("chn")
    assert_equal 250.0, ServiceRequest.vip_price("CHN")
    assert_equal 25.0, ServiceRequest.tour_program_price("CHN")
  end

  test "insurance price uses the country rate with the age coefficient" do
    @china.update!(service_insurance_per_day: "3")
    req = ServiceRequest.create!(kind: "insurance", email: "a@example.com", citizenship: "CHN",
                                 full_name: "Li Wei", passport_number: "E1", birth_date: "1990-01-01",
                                 date_from: Date.current + 10, date_to: Date.current + 19)
    assert_equal 30.0, req.price.to_f

    old = ServiceRequest.create!(kind: "insurance", email: "a@example.com", citizenship: "CHN",
                                 full_name: "Li Wei", passport_number: "E1",
                                 birth_date: (Date.current + 10 - 75.years).iso8601,
                                 date_from: Date.current + 10, date_to: Date.current + 19)
    assert_equal 75.0, old.price.to_f # 10 × 3 × 2.5
  end

  test "package prices index lists only countries with invitation prices" do
    @china.update!(price_single: "15", price_multi: "40")
    @india.update!(service_vip: "100")
    assert_equal({ "CHN" => { "single" => 15.0, "multi" => 40.0 } }, Country.package_prices_index.slice("CHN", "IND"))
  end
end
