require "test_helper"

# Страница «Импорт заявок»: загрузка → предпросмотр → создание (данные выдуманные).
class InvitationImportAdminTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    Country.unscoped.find_or_create_by!(code: 'IND') { |c| c.title = 'India'; c.title_ru = 'Индия' }
    @admin = AdminUser.find_or_create_by!(email: "admin-test@example.com") do |u|
      u.password = u.password_confirmation = "password123"
    end
    sign_in @admin
  end

  test "upload, adjust group data and create invitations" do
    get admin_invitation_import_path
    assert_response :success
    assert_select "input[type=file][name=file]"

    post admin_invitation_import_preview_path,
         params: { file: fixture_file_upload("invitation_import.xlsx") }
    follow_redirect!
    assert_select "td", text: "TESTOV"
    assert_select "select[name='import[mapping][7]'] option[selected][value=passport]"

    post admin_invitation_import_preview_path,
         params: { import: { defaults: { arival_date: "09.11.2026", departure_date: "15.11.2026" },
                             package: "single_90", currency: "eur", tariff: "default", purpose: "tourism",
                             status: "in_progress", agency: "1", mapping: { "1" => "surname", "2" => "name", "3" => "middlename",
                                                                            "4" => "sex", "5" => "citizenship", "6" => "birthDate",
                                                                            "7" => "passport", "8" => "cities" } } }
    follow_redirect!
    assert_select "td", text: "09.11.2026"

    assert_difference -> { Invitation.count }, 2 do
      post admin_invitation_import_run_path, params: { import: { rows: { "6" => "skip" } } }
    end
    assert_match "Создано заявок: 2", flash[:notice]
    inv = Invitation.find_by(passport: "ZZ0000001")
    assert_equal ["09.11.2026", "single_90", true], [inv.arival_date, inv.package, inv.agency]
    assert_nil session[:invitation_import]
  end

  test "invitations index links to the import" do
    get admin_invitations_path
    assert_select "a[href='#{admin_invitation_import_path}']"
  end
end
