require "test_helper"

# Создание заявки вручную из админки: страница /admin/invitations/new
# падала на nil.to_sym (у новой заявки нет валюты и тарифа).
class InvitationsAdminTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @admin = AdminUser.find_or_create_by!(email: "admin-test@example.com") do |u|
      u.password = u.password_confirmation = "password123"
    end
    sign_in @admin
  end

  test "new invitation page renders with currency and tariff selects" do
    get new_admin_invitation_path
    assert_response :success
    assert_select "select[name='invitation[currency]']"
    assert_select "select[name='invitation[tariff]']"
    assert_select "select[name='invitation[package]'] option[value=single]"
  end

  test "invitation created in admin gets the tariff price unless a price is entered" do
    assert_difference -> { Invitation.count }, 1 do
      post admin_invitations_path, params: { invitation: { currency: "usd", tariff: "default", package: "double",
                                                           surname: "TEST", status: "in_progress", purpose: "tourism" } }
    end
    assert_equal 17.0, Invitation.last.price

    post admin_invitations_path, params: { invitation: { currency: "eur", tariff: "default", package: "single",
                                                         price: "5", surname: "TEST2", status: "in_progress", purpose: "tourism" } }
    assert_equal 5.0, Invitation.last.price
  end

  test "edit form: date of birth under sex, citizenship separates it from travel dates; new room types" do
    inv = Invitation.create!(currency: "usd", tariff: "default", package: "single", email: "a@example.com")
    get edit_admin_invitation_path(inv)
    assert_response :success
    order = %w[sex birthDate citizenship arival_date departure_date].map do |f|
      response.body.index("name=\"invitation[#{f}]\"")
    end
    assert_equal order.sort, order, "fields out of order: #{order.inspect}"
    ["Triple (TRPL)", "Quad (QDPL)", "Dormitory (DORM)"].each do |room|
      assert_select "select[name='invitation[accomodation]'] option", text: room
    end
  end

  test "edit form shows stay days next to departure date" do
    inv = Invitation.create!(currency: "usd", tariff: "default", package: "single",
                             arival_date: "05.12.2026", departure_date: "02.03.2027")
    get edit_admin_invitation_path(inv)
    assert_select "#stay_days", text: "88 days"
    assert_includes response.body, "invitation_departure_date"

    get admin_invitation_path(inv)
    assert_includes response.body, "02.03.2027 (88 days)"
  end

  test "tour program offer button on a done invitation sends the email once clicked" do
    inv = Invitation.create!(currency: "usd", tariff: "default", package: "single", email: "c@example.com", status: "done")
    get admin_invitation_path(inv)
    assert_select "a[href='#{send_tour_program_offer_admin_invitation_path(inv)}']", text: "Предложить программу тура"

    assert_emails 1 do
      post send_tour_program_offer_admin_invitation_path(inv)
    end
    assert_includes inv.reload.offers_sent, "tour_program"
    get admin_invitation_path(inv)
    assert_select "a", text: "Программа тура (уже отправлено)"
  end

  test "countries admin saves per-country prices" do
    Country.unscoped.where(code: "ZZZ").delete_all
    country = Country.create!(code: "ZZZ", title: "Testland")
    get edit_admin_country_path(country)
    assert_response :success
    assert_select "input[name='country[price_single]']"
    assert_select "input[name='country[service_tour_program]']"

    patch admin_country_path(country), params: { country: { price_single: "15", service_vip: "199" } }
    assert_equal({ "single" => 15.0 }, country.reload.package_prices)
    assert_equal({ "vip" => 199.0 }, country.service_prices)

    get admin_countries_path(scope: "custom_prices")
    assert_response :success
    assert_includes response.body, "Testland"
  end
end
