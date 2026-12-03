# Страницы доп. услуг: страховка, ЖД билеты, VIP-встреча в аэропорту.
# Все три формы отправляются в #create; тип услуги — в параметре kind.
#
# Ссылка из письма может нести ?ref=<verify_token приглашения>: тогда форма
# предзаполняется ФИО, гражданством и датами поездки, а заявка привязывается
# к приглашению. Паспорт и email не подставляются — токен напечатан в QR.
class ServiceRequestsController < ApplicationController
  PAGES = {
    'insurance' => 'insurance',
    'train'     => 'train',
    'vip'          => 'vip',
    'tour_program' => 'tour_program'
  }.freeze

  before_action -> { response.set_header("X-Robots-Tag", "noindex") }, only: :create
  # Тариф (/in → custom_20) переносится по ссылкам, чтобы не сбрасывались цены.
  before_action -> { @tariff = (params[:tariff].presence || (INDIA_TARIFF if india_domain?))&.to_sym }

  def insurance
    show_page('insurance')
  end

  def train
    show_page('train')
  end

  def vip
    show_page('vip')
  end

  def tour_program
    show_page('tour_program')
  end

  def create
    kind = params[:kind].to_s
    return head(:not_found) unless PAGES.key?(kind)

    @service_request = ServiceRequest.new(service_request_params.merge(kind: kind))
    @service_request.invitation = Invitation.find_by(verify_token: params[:ref]) if params[:ref].present?
    if @service_request.invitation.nil? && @service_request.invitation_ref.present?
      @service_request.invitation = find_invitation_by_number(@service_request.invitation_ref)
    end

    is_dev = Rails.env.development? || Rails.env.test?
    cf_ok  = is_dev || verify_turnstile(model: @service_request).success?

    if cf_ok && @service_request.save
      @service_request.notify!
      redirect_to page_path(kind, tariff: params[:tariff].presence), notice: success_message(@service_request)
    else
      @ref = params[:ref]
      render PAGES[kind], status: :unprocessable_entity
    end
  end

  private

  def show_page(kind)
    @ref = params[:ref].presence
    @service_request = ServiceRequest.new(kind: kind)
    prefill_from_invitation(@service_request, Invitation.find_by(verify_token: @ref)) if @ref
    # На индийской странице гражданство Индии подставлено заранее (его можно сменить).
    @service_request.citizenship ||= "IND" if helpers.india_pricing? && Country.exists?(code: "IND")
    render PAGES[kind]
  end

  def prefill_from_invitation(service_request, invitation)
    return unless invitation

    service_request.surname     = invitation.surname.presence
    service_request.given_name  = invitation.name.presence
    service_request.middle_name = invitation.middlename.presence
    service_request.citizenship = invitation.citizenship
    service_request.birth_date  = parse_date(invitation.birthDate)&.iso8601 if service_request.insurance?
    arrival   = parse_date(invitation.arival_date)
    departure = parse_date(invitation.departure_date)
    service_request.date_from = arrival if arrival && arrival >= Time.zone.today
    service_request.date_to   = departure if service_request.insurance? && departure && arrival && departure >= arrival
    service_request.invitation_ref = invitation.current_id if service_request.vip? || service_request.tour_program?
  end

  # Номер приглашения (10 цифр, как в PDF) или номер заявки (id — из письма о заказе).
  def find_invitation_by_number(value)
    number = value.to_s.strip.delete_prefix('№').delete_prefix('No.').strip
    Invitation.find_by(invitation_number: number) ||
      (number.match?(/\A\d{1,9}\z/) ? Invitation.find_by(id: number) : nil)
  end

  def parse_date(value)
    Date.strptime(value.to_s, "%d.%m.%Y")
  rescue ArgumentError
    nil
  end

  def page_path(kind, **query)
    query = query.compact
    { 'insurance' => insurance_path(query), 'train' => train_tickets_path(query),
      'vip' => airport_transfer_path(query), 'tour_program' => tour_program_path(query) }[kind]
  end

  def success_message(service_request)
    case service_request.kind
    when 'insurance'
      "Thank you! We have received your insurance request (#{service_request.price_label}). " \
        "We will contact you by email with payment details and your policy."
    when 'train'
      "Thank you! We have received your train ticket request. " \
        "We will send you the available options and the exact price by email."
    when 'tour_program'
      "Thank you! We have received your tour program request (#{service_request.price_label}). " \
        "We will contact you by email with payment details and prepare your itinerary."
    else
      "Thank you! We have received your VIP meeting request. Our manager will contact you by email shortly."
    end
  end

  def service_request_params
    params.fetch(:service_request, {}).permit(
      :surname, :given_name, :middle_name, :birth_date, :email, :phone, :citizenship, :passport_number, :date_from, :date_to, :comments,
      :from_city, :to_city, :departure_time, :seat_class, :passengers,
      :arrival_time, :flight_number, :hotel_address, :invitation_ref,
      :passport_copy, :visa_copy
    )
  end
end
