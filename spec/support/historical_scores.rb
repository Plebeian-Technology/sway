# frozen_string_literal: true

# @lat: [[continuous-integration#Optional historical scores in tests]]
RSpec.configure do |config|
  config.before(:each, :historical_scores) do
    next if HistoricalScoreExplanation.table_exists?

    HistoricalScoreExplanation.connection_pool.with_connection do |connection|
      connection.create_table(:historical_score_explanations) do |t|
        t.references :user, null: false
        t.references :legislator
        t.string :score_type, null: false
        t.string :title, null: false
        t.text :body, null: false
        t.float :delta
        t.float :before_score
        t.float :after_score
        t.json :bills_summary, null: false
        t.timestamps
      end
    end
    HistoricalScoreExplanation.reset_column_information
  end

  config.around(:each, :historical_scores) do |example|
    example.run
  ensure
    HistoricalScoreExplanation.reset_column_information
  end
end
