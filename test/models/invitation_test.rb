require "test_helper"

class InvitationTest < ActiveSupport::TestCase
  test "normalize_date_string handles user-typed formats" do
    assert_equal "20.08.2026", Invitation.normalize_date_string("20/08/2026")
    assert_equal "04.12.1987", Invitation.normalize_date_string("04 12 1987")
    assert_equal "20.08.2026", Invitation.normalize_date_string("20-08-2026")
    assert_equal "20.08.2026", Invitation.normalize_date_string("2026-08-20")
    assert_equal "20.08.2026", Invitation.normalize_date_string("20.08.2026")
    assert_equal "05.08.2026", Invitation.normalize_date_string("5.8.2026")
  end

  test "normalize_date_string rejects unparseable values" do
    assert_nil Invitation.normalize_date_string("")
    assert_nil Invitation.normalize_date_string(nil)
    assert_nil Invitation.normalize_date_string("august 20, 2026")
    assert_nil Invitation.normalize_date_string("20/08/26")
    assert_nil Invitation.normalize_date_string("32.13.2026")
  end

  test "date fields are normalized on save" do
    invitation = Invitation.new(
      currency: "usd", tariff: "default", package: "single",
      birthDate: "04 12 1987",
      arival_date: "20/08/2026",
      departure_date: "not a date"
    )
    invitation.save!

    assert_equal "04.12.1987", invitation.birthDate
    assert_equal "20.08.2026", invitation.arival_date
    assert_equal "not a date", invitation.departure_date
  end

  test "invitations created in the same minute get distinct sequential numbers" do
    travel_to Time.zone.local(2026, 10, 23, 12, 50, 47) do
      attrs = { currency: "usd", tariff: "default", package: "single" }
      first  = Invitation.create!(attrs)
      second = Invitation.create!(attrs)

      assert_equal "2310261250", first.invitation_number
      assert_equal "2310261251", second.invitation_number
      assert_equal "2310261251", second.current_id
    end
  end

  test "next_number keeps leading zero" do
    assert_equal "0510261547", Invitation.next_number("0510261546")
  end

  test "new invitation defaults: not agency, seal printed, normal seal position" do
    invitation = Invitation.create!(currency: "usd", tariff: "default", package: "single")

    assert_not invitation.agency?
    assert invitation.print_seal?
    assert_not invitation.seal_high?
  end

  test "duplicate and cancelled invitations are excluded from active scope" do
    attrs = { currency: "usd", tariff: "default", package: "single" }
    done      = Invitation.create!(attrs.merge(status: "done"))
    duplicate = Invitation.create!(attrs.merge(status: "duplicate"))
    cancelled = Invitation.create!(attrs.merge(status: "cancelled", cancel_reason: "passport typo"))

    assert_includes Invitation.active, done
    assert_not_includes Invitation.active, duplicate
    assert_not_includes Invitation.active, cancelled
    assert duplicate.void?
    assert cancelled.void?
    assert_not done.void?
  end

  test "unknown status is rejected" do
    invitation = Invitation.new(currency: "usd", tariff: "default", package: "single", status: "deleted")

    assert_not invitation.valid?
    assert invitation.errors[:status].any?
  end

  test "hotel picker option includes city" do
    hotel = Hotel.new(name: "Cosmos", city: " Moscow ")

    assert_equal "Moscow", hotel.as_picker_option[:city]
  end

  test "citizens of India and Nepal get the India tariff on the default page" do
    ind = Invitation.create!(currency: "eur", tariff: "default", package: "single", citizenship: "IND")
    assert_equal ["custom_20", "usd", 15.0], [ind.tariff, ind.currency, ind.price]

    npl = Invitation.create!(currency: "eur", tariff: "default", package: "multi", citizenship: "NPL")
    assert_equal ["custom_20", "usd", 30.0], [npl.tariff, npl.currency, npl.price]
  end

  test "India tariff is not applied to other citizens, special tariffs or packages it lacks" do
    other = Invitation.create!(currency: "eur", tariff: "default", package: "single", citizenship: "DEU")
    assert_equal ["default", 9.99], [other.tariff, other.price]

    sale = Invitation.create!(currency: "usd", tariff: "sale_10", package: "single", citizenship: "IND")
    assert_equal ["sale_10", 10.0], [sale.tariff, sale.price]

    usa = Invitation.create!(currency: "eur", tariff: "default", package: "multi_usa", citizenship: "IND")
    assert_equal ["default", 44.99], [usa.tariff, usa.price]
  end

  test "new invitations from an email once marked as agency become agency automatically" do
    attrs = { currency: "usd", tariff: "default", package: "single" }
    first = Invitation.create!(attrs.merge(email: "Agent@Example.com"))
    assert_not first.agency?
    assert_not Invitation.create!(attrs.merge(email: "agent@example.com")).agency?

    first.update!(agency: true)
    assert Invitation.create!(attrs.merge(email: " agent@example.com ")).agency?
    assert_not Invitation.create!(attrs.merge(email: "other@example.com")).agency?
  end

  test "stay days count both arrival and departure days" do
    inv = Invitation.new(arival_date: "05.12.2026", departure_date: "02.03.2027")
    assert_equal 88, inv.stay_days
    assert_equal 1, Invitation.new(arival_date: "05.12.2026", departure_date: "05.12.2026").stay_days
    assert_nil Invitation.new(arival_date: "05.12.2026", departure_date: "01.12.2026").stay_days
    assert_nil Invitation.new(arival_date: "", departure_date: "01.12.2026").stay_days
  end
end
