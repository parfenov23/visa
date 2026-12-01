require "test_helper"

class InvitationMailerTest < ActionMailer::TestCase
  setup do
    @smtp_to = ENV["SMTP_TO_EMAIL"]
    ENV["SMTP_TO_EMAIL"] = "manager@example.com"
    @invitation = Invitation.create!(currency: "usd", tariff: "default", package: "single",
                                     email: "client@example.com", citizenship: "CN")
  end

  teardown { ENV["SMTP_TO_EMAIL"] = @smtp_to }

  test "manager notification: subject with email and order number, reply goes to the client" do
    mail = InvitationMailer.new_order(@invitation)

    assert_equal ["manager@example.com"], mail.to
    assert_equal ["client@example.com"], mail.reply_to
    assert_equal "client@example.com New Order #{@invitation.id}", mail.subject
    assert_includes mail.body.encoded, "<b>client@example.com</b> New Order <b>#{@invitation.id}</b>"
  end

  test "client copy keeps its subject and has no reply-to override" do
    mail = InvitationMailer.new_order(@invitation, true)

    assert_equal ["client@example.com"], mail.to
    assert_nil mail.reply_to
    assert_equal "New application on the website", mail.subject
  end

  test "service request notification uses the same subject format" do
    sr = ServiceRequest.create!(kind: "insurance", email: "a@example.com", citizenship: "CN",
                                full_name: "Li Wei", passport_number: "E1234567",
                                date_from: Date.current + 10, date_to: Date.current + 19,
                                birth_date: "1990-05-01")
    mail = ServiceRequestMailer.admin_notification(sr)

    assert_equal ["a@example.com"], mail.reply_to
    assert_equal "a@example.com New Order #{sr.id} — #{sr.kind_title}", mail.subject
  end
end
