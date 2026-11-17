# frozen_string_literal: true

class CreatePdfExtractionMeasurements < ActiveRecord::Migration[8.1]
  def change
    create_table :pdf_extraction_measurements do |t|
      t.string :extractor, null: false
      t.string :pdf_path, null: false
      t.string :outcome, null: false
      t.string :mode, null: true
      t.integer :wall_ms, null: false
      t.integer :service_wait_ms, null: true
      t.integer :service_duration_ms, null: true
      t.integer :native_ms, null: true
      t.integer :render_ms, null: true
      t.integer :ocr_ms, null: true
      t.integer :page_count, null: true
      t.integer :ocr_page_count, null: true
      t.integer :cpu_ms, null: true
      t.integer :peak_rss_kb, null: true
      t.integer :text_chars, null: true
      t.boolean :truncated, null: false, default: false
      t.string :error, null: true, limit: 300
      t.datetime :created_at, null: false
    end

    add_index :pdf_extraction_measurements, :created_at,
      name: "index_pdf_extraction_measurements_on_created_at"
    add_index :pdf_extraction_measurements, %i[extractor created_at],
      name: "index_pdf_extraction_measurements_on_extractor_and_created_at"
  end
end
