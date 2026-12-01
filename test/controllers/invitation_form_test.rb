require "test_helper"

# Контракт формы заявки на главной с InvitationsController#create:
# name-атрибуты полей, hidden tariff/currency, action/method.
class InvitationFormTest < ActionDispatch::IntegrationTest
  # В test-окружении Turnstile не отключён (в отличие от development) —
  # подменяем проверку только в этом процессе тестов.
  module TurnstilePasses
    def verify_turnstile(*)
      Struct.new(:success?).new(true)
    end
  end
  InvitationsController.prepend(TurnstilePasses)

  FIELD_NAMES = %w[
    package surname name middlename sex citizenship birthDate
    arival_date departure_date passport visa_obtain_place cities hotels
    email promocode comments currency tariff
  ].freeze

  test "home page renders the application form with the expected field names" do
    get root_path
    assert_response :success

    assert_select "form#invitationForm[action=?][method=post]", invitations_path do
      FIELD_NAMES.each do |field|
        assert_select "[name=?]", field, { count: 1 }, "field #{field} is missing"
      end
      assert_select "input[type=hidden][name=tariff]"
      assert_select "input[type=hidden][name=currency]"
      assert_select "select#invitation_type_id option[data-price]"
      assert_select "button[type=submit]", text: /GET INVITATION AND INVOICE/
      FIELD_NAMES.each do |field|
        next if %w[currency tariff].include?(field)
        id = css_select("form#invitationForm [name=#{field}]").first["id"]
        assert_select "label[for=?]", id, { minimum: 1 }, "label for #{field} is missing"
      end
    end
  end

  test "/in keeps the custom_20 tariff in the form" do
    get "/in"
    assert_response :success
    assert_select "form#invitationForm input[name=tariff][value=custom_20]"
  end

  test "posting the form params creates an invitation" do
    year = Date.current.year + 1
    params = {
      currency: "usd", tariff: "default", package: "single_90",
      arival_date: "10.06.#{year}", departure_date: "20.06.#{year}",
      surname: "TESTOV", name: "IVAN", middlename: "", sex: "1", citizenship: "IND",
      birthDate: "05.04.1990", passport: "Z1234567", visa_obtain_place: "", cities: "",
      hotels: "", email: "test@example.com", promocode: "", comments: "", submit: ""
    }

    assert_difference -> { Invitation.count }, 1 do
      post invitations_path, params: params
    end
    assert_redirected_to root_path(tariff: "default")
    assert_equal "submission_success", flash[:popup]

    inv = Invitation.last
    assert_equal "TESTOV", inv.surname
    assert_equal "IND", inv.citizenship
    assert_equal "Z1234567", inv.passport
    assert_equal "test@example.com", inv.email
  end

  test "package options carry India prices for the citizenship switch" do
    get root_path
    assert_select "select#countrySelect[data-india-codes*=IND]"
    assert_select "select#invitation_type_id option[value=single][data-india-price=?]", "$ 15"
    assert_select "#invIndiaNote[hidden]"
  end

  test "main and India pages explain how to fill surname and middle name" do
    ["/in", root_path].each do |path|
      get path
      assert_select "#surname-hint", text: /dash/
      assert_select "#middlename-hint", text: /leave this field empty/
    end
  end

  test "main page has no words glued by inline tags" do
    get root_path
    text = Nokogiri::HTML(response.body).text.gsub(/\s+/, " ")
    assert_includes text, "consists of a tourist confirmation and a tourist voucher"
    assert_includes text, "within 60 minutes."
    assert_includes text, "Russian tourist visa you must have"
    assert_includes text, "Medical Insurance for Russia Online"
  end

  test "Russian tourist voucher link appears once at the bottom of the page" do
    get root_path
    assert_equal 1, response.body.scan(/>\s*Russian tourist voucher\s*</).size
  end

  test "citizenship prices from admin are passed to the form on the base tariff only" do
    Country.unscoped.where(code: "CHN").delete_all
    Country.create!(code: "CHN", title: "China", price_single: "15", price_multi: "29.5")

    get root_path
    data = JSON.parse(css_select("select#countrySelect").first["data-country-prices"])
    assert_equal({ "single" => "$ 15", "multi" => "$ 29.50" }, data["CHN"])

    get root_path(tariff: "sale_10")
    assert_nil css_select("select#countrySelect").first["data-country-prices"]
  end
end
