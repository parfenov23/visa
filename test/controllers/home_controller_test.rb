require "test_helper"

class HomeControllerTest < ActionDispatch::IntegrationTest
  test "terms page shows the public offer agreement" do
    get terms_path
    assert_response :success
    assert_select "h1", text: /Public Offer Agreement/
    assert_includes response.body, "Strictly Non-Refundable"
    assert_select "a[href='https://visa.kdmid.ru/'][target=_blank]"
  end

  test "old terms PDF link redirects to the terms page" do
    get "/files/Terms_and_Conditions.pdf"
    assert_redirected_to "/terms"
  end

  test "footer links to the terms page" do
    get root_path
    assert_select ".site-footer a[href='/terms']", text: /Terms and conditions/
  end

  test "main page shows insurance card at 2 USD per day" do
    get root_path
    assert_response :success
    assert_includes response.body, "Medical Insurance for Russia"
    assert_includes response.body, "$ 2 / day"
  end

  test "indian page shows insurance card at 1.35 USD per day" do
    get "/in"
    assert_response :success
    assert_includes response.body, "$ 1.35 / day"
  end

  test "visitor from India sees custom_20 prices on the main page" do
    with_geo_file("127.0.0.0,127.255.255.255,IN\n") do
      get root_path
      assert_response :success
      assert_select 'input[name="tariff"][value="custom_20"]'
      assert_includes response.body, "$ 1.35 / day"

      get root_path(currency: "eur")
      assert_select 'input[name="tariff"][value="default"]'
    end
  end

  test "india geo prices can be switched off" do
    with_geo_file("127.0.0.0,127.255.255.255,IN\n") do
      ENV["INDIA_GEO_PRICES"] = "off"
      get root_path
      assert_select 'input[name="tariff"][value="default"]'
    ensure
      ENV.delete("INDIA_GEO_PRICES")
    end
  end

  private

  def with_geo_file(content)
    file = Rails.root.join("tmp/test_geo_#{SecureRandom.hex(4)}.csv")
    File.write(file, content)
    previous = ENV["GEO_COUNTRY_FILE"]
    ENV["GEO_COUNTRY_FILE"] = file.to_s
    yield
  ensure
    ENV["GEO_COUNTRY_FILE"] = previous
    File.delete(file) if file && File.exist?(file)
  end
end
