class InvitationMailer < ApplicationMailer
  # Письмо о новой заявке. is_user = true — копия клиенту, иначе — менеджеру
  # (SMTP_TO_EMAIL). Письмо менеджеру: тема «<email> New Order <№>» (по ней
  # же Gmail-фильтр ставит ярлык «Заявка») и Reply-To на клиента, чтобы
  # «Ответить» сразу адресовалось заявителю.
  def new_order(invitation, is_user = false)
    @order_date = invitation.created_at
    @order_number = invitation.id
    @order_url = "https://#{$SITE_HOST}#{ENV['ADMIN_URL']}/invitations/#{@order_number}"
    @invitation = invitation
    @hide_btn = is_user

    if is_user
      mail(to: invitation.email, subject: "New application on the website")
    else
      mail(to: ENV['SMTP_TO_EMAIL'], reply_to: invitation.email.presence,
           subject: self.class.admin_subject(invitation.email, @order_number))
    end
  end

  # «client@email.com New Order 5047». В теме письма жирный шрифт невозможен —
  # email и номер выделены жирным в шапке самого письма.
  def self.admin_subject(email, number, suffix = nil)
    subject = [email.presence, "New Order #{number}"].compact.join(' ')
    suffix.present? ? "#{subject} — #{suffix}" : subject
  end
end
