# Южный Судан был добавлен через админку с флагом "ss" и последней позицией,
# поэтому стоял в самом низу списка гражданств (после Zimbabwe). Ставим
# эмодзи-флаг и позицию South Ossetia: список сортируется по (position, title),
# при равной позиции страна встаёт по алфавиту сразу после South Ossetia.
class FixSouthSudanCountry < ActiveRecord::Migration[7.0]
  class MigrationCountry < ActiveRecord::Base
    self.table_name = 'countries'
  end

  def up
    country = MigrationCountry.where('UPPER(code) = ?', 'SSD').first ||
              MigrationCountry.where('title ILIKE ?', '%South Sudan%').first ||
              MigrationCountry.new(code: 'SSD')
    ossetia = MigrationCountry.where('UPPER(code) = ?', 'OST').first
    country.update!(title: 'South Sudan', title_ru: country.title_ru.presence || 'Южный Судан',
                    flag: "\u{1F1F8}\u{1F1F8}", position: ossetia&.position || 0)
  end

  def down; end
end
