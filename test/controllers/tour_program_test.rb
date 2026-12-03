require "test_helper"

class TourProgramTest < ActionDispatch::IntegrationTest
  setup do
    @smtp_to = ENV["SMTP_TO_EMAIL"]
    ENV["SMTP_TO_EMAIL"] = "admin@example.com"
    @invitation = Invitation.create!(currency: "usd", tariff: "default", package: "single",
                                     email: "client@example.com", citizenship: "CN", status: "done")
  end

  teardown { ENV["SMTP_TO_EMAIL"] = @smtp_to }

  test "page has the order dialog closed by default and opened from the email link" do
    get tour_program_path
    assert_response :success
    assert_select "dialog#tourDialog:not([data-open])"
    assert_select "input[name='service_request[invitation_ref]'][required]"
    assert_select "#tourRefHint", text: /Order Number.*Invitation Number/m
    %w[tourRef tourEmail tourComments].each { |id| assert_select "label[for=#{id}] + ##{id}" }
    assert_includes response.body, "USD 20"

    get tour_program_path(ref: @invitation.verify_token)
    assert_select "dialog#tourDialog[data-open='1']"
    assert_select "input[name='service_request[invitation_ref]'][value=?]", @invitation.current_id.to_s
    # Email по токену из QR не подставляется.
    assert_select "input[name='service_request[email]'][value]", count: 0
  end

  test "order by invitation number links the invitation and sends emails" do
    assert_difference -> { ServiceRequest.count }, 1 do
      assert_emails 2 do
        post service_requests_path, params: {
          kind: "tour_program",
          service_request: { invitation_ref: @invitation.current_id, email: "client@example.com", comments: "Moscow 3 days" }
        }
      end
    end
    req = ServiceRequest.last
    assert_redirected_to tour_program_path
    assert_equal ["tour_program", 20.0, @invitation], [req.kind, req.price.to_f, req.invitation]
  end

  test "order by order number (id) works too, and the citizenship price applies" do
    Country.unscoped.where(code: "CN").delete_all
    Country.create!(code: "CN", title: "China", service_tour_program: "30")
    post service_requests_path, params: {
      kind: "tour_program", service_request: { invitation_ref: @invitation.id.to_s, email: "client@example.com" }
    }
    assert_equal [@invitation, 30.0], [ServiceRequest.last.invitation, ServiceRequest.last.price.to_f]
  end

  test "number is required" do
    assert_no_difference -> { ServiceRequest.count } do
      post service_requests_path, params: { kind: "tour_program", service_request: { email: "client@example.com" } }
    end
    assert_response :unprocessable_entity
    assert_select "dialog#tourDialog[data-open='1']"
    assert_includes response.body, "Please enter your Order Number or Invitation Number"
  end

  test "offer email has the text from the spec and a button to the order page" do
    mail = OffersMailer.tour_program(@invitation)
    body = mail.body.encoded
    assert_equal ["client@example.com"], mail.to
    assert_includes body, "border control officers routinely ask foreign nationals"
    assert_includes body, "Order Tour Program"
    assert_includes body, "/tour-program?ref=#{@invitation.verify_token}"
    assert_includes body, "USD 20"
  end
end
