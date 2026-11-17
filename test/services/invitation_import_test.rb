require "test_helper"

# Импорт списков заявителей из файлов разного вида (данные выдуманные).
class InvitationImportTest < ActiveSupport::TestCase
  setup do
    [%w[IND India Индия], %w[NPL Nepal Непал], %w[RUS Russia Россия]].each do |code, title, title_ru|
      Country.unscoped.find_or_create_by!(code: code) { |c| c.title = title; c.title_ru = title_ru }
    end
    @tokens = []
  end

  teardown { @tokens.each { |t| InvitationImport.discard(t) } }

  def store(path, name = File.basename(path))
    upload = Rack::Test::UploadedFile.new(path, nil, true, original_filename: name)
    InvitationImport.store(upload).tap { |t| @tokens << t }
  end

  def store_csv(text)
    file = Tempfile.new(%w[list .csv])
    file.write(text)
    file.close
    store(file.path, 'list.csv')
  end

  test "finds the header row on the right sheet and maps differently named columns" do
    import = InvitationImport.new(store(file_fixture("invitation_import.xlsx").to_s),
                                  defaults: { 'arival_date' => '09.11.2026', 'departure_date' => '2026-11-15' })

    assert_equal "Group 7 Applicants", import.sheet_name
    assert_equal 2, import.header_index
    assert_equal %w[surname name middlename sex citizenship birthDate passport cities].sort, import.mapping.values.sort

    rows = import.rows
    assert_equal 3, rows.size

    first, second, third = rows.map(&:attrs)
    assert_equal({ 'surname' => 'TESTOV', 'name' => 'IVAN', 'sex' => '1', 'citizenship' => 'IND', 'birthDate' => '01.02.1990',
                   'passport' => 'ZZ0000001', 'cities' => 'MOSCOW', 'arival_date' => '09.11.2026',
                   'departure_date' => '15.11.2026' }, first)

    assert_nil second['surname'], '"-" считается пустым'
    assert_equal 'SINGH', second['middlename']
    assert_equal 'NPL', second['citizenship']
    assert_equal '31.12.1985', second['birthDate']
    assert_equal 'ZZ0000002', second['passport']
    assert_equal 'Moscow, Kazan', second['cities']

    assert_equal '0', third['sex']
    assert_equal 'RUS', third['citizenship']
    assert_equal '15.07.1999', third['birthDate']
    assert_includes rows.last.warnings, 'нет номера паспорта'
  end

  test "creates invitations with group defaults and auto price" do
    import = InvitationImport.new(store(file_fixture("invitation_import.xlsx").to_s),
                                  defaults: { 'arival_date' => '09.11.2026', 'departure_date' => '15.11.2026' })

    result = nil
    assert_difference -> { Invitation.count }, 3 do
      result = import.import!({}, 'package' => 'single', 'currency' => 'eur', 'tariff' => 'default', 'agency' => true)
    end
    assert_empty result[:failed]

    inv = Invitation.find_by(passport: 'ZZ0000001')
    assert_equal 'IND', inv.citizenship
    assert inv.agency?
    assert_equal 'custom_20', inv.tariff, 'гражданам Индии — индийский тариф'
    assert_equal 15.0, inv.price
    assert inv.seal_left.present? && inv.seal_left != inv.seal_right
  end

  test "skips a passport that is already in the database and fills in an existing invitation without passport" do
    dup = Invitation.create!(surname: 'TESTOV', name: 'IVAN', passport: 'ZZ0000001', status: 'in_progress')
    blank = Invitation.create!(surname: 'EXAMPLE', name: 'ANNA', birthDate: '15.07.1999', status: 'in_progress')

    import = InvitationImport.new(store(file_fixture("invitation_import.xlsx").to_s))
    rows = import.rows.index_by { |r| r.attrs['name'] }
    assert_equal ['skip', dup], [rows['IVAN'].action, rows['IVAN'].match]
    assert_equal ['update', blank], [rows['ANNA'].action, rows['ANNA'].match]

    result = import.import!
    assert_equal 1, result[:created].size
    assert_equal [blank], result[:updated]
    assert_equal 'RUS', blank.reload.citizenship
    assert_equal 'EXAMPLE', blank.surname
  end

  test "csv with full name column, russian headers and US dates" do
    token = store_csv(<<~CSV)
      №;ФИО;Пол;Гражданство;Дата рождения;Номер паспорта;Дата въезда;Дата выезда
      1;SAMPLE PERSON ONE;жен;Индия;12/31/1990;AB 123;20.11.2026;30.11.2026
      2;;;;;;;
    CSV
    rows = InvitationImport.new(token).rows

    assert_equal 1, rows.size
    a = rows.first.attrs
    assert_equal ['SAMPLE', 'PERSON ONE', '0', 'IND', '31.12.1990', 'AB123', '20.11.2026', '30.11.2026'],
                 a.values_at('surname', 'name', 'sex', 'citizenship', 'birthDate', 'passport', 'arival_date', 'departure_date')
  end

  test "csv in windows-1251 from russian excel" do
    file = Tempfile.new(%w[list .csv], binmode: true)
    file.write("Фамилия;Имя;Паспорт\nОБРАЗЕЦ;ТЕСТ;X9\n".encode('Windows-1251'))
    file.close
    rows = InvitationImport.new(store(file.path, 'list.csv')).rows
    assert_equal [%w[ОБРАЗЕЦ ТЕСТ X9]], rows.map { |r| r.attrs.values_at('surname', 'name', 'passport') }
  end

  test "manual column mapping when the file has no headers" do
    token = store_csv("SAMPLE,ONE,X1\nEXAMPLE,TWO,X2\n")
    import = InvitationImport.new(token)
    assert_nil import.header_index

    import = InvitationImport.new(token, mapping: { '0' => 'surname', '1' => 'name', '2' => 'passport' })
    assert_equal [%w[SAMPLE ONE X1], %w[EXAMPLE TWO X2]], import.rows.map { |r| r.attrs.values_at('surname', 'name', 'passport') }
  end

  test "value parsers" do
    assert_equal '05.03.2005', InvitationImport.parse_date('05-03-2005')
    assert_equal '05.03.1999', InvitationImport.parse_date('05/03/99', past: true)
    assert_equal '01.01.1999', InvitationImport.parse_date(36161.0)
    assert_equal '07.04.1991', InvitationImport.parse_date('7 Apr 1991')
    assert_nil InvitationImport.parse_date('скоро')

    assert_equal '1', InvitationImport.parse_sex('MALE')
    assert_equal '0', InvitationImport.parse_sex('Ж')
    assert_nil InvitationImport.parse_sex('?')

    countries = Country.unscoped.to_a
    assert_equal 'IND', InvitationImport.parse_citizenship('INDIAN', countries)
    assert_equal 'IND', InvitationImport.parse_citizenship('ind', countries)
    assert_equal 'NPL', InvitationImport.parse_citizenship('Nepalese', countries)
    assert_equal 'RUS', InvitationImport.parse_citizenship('россия', countries)
    assert_nil InvitationImport.parse_citizenship('Atlantis', countries)
  end

  test "rejects unsupported files" do
    file = Tempfile.new(%w[list .pdf])
    upload = Rack::Test::UploadedFile.new(file.path, nil, true, original_filename: 'list.pdf')
    assert_raises(InvitationImport::Error) { InvitationImport.store(upload) }
  end
end
