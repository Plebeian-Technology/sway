# frozen_string_literal: true

module Rails
  class << self
    attr_accessor :root
  end

  def self.env = ActiveSupport::StringInquirer.new("test")
  def self.logger = Logger.new(nil)
end

module Legislation
  module ArtifactFloor
    class << self
      attr_accessor :bills_text_floor
    end
  end
end

module FixtureLogging
  def error(*) = nil
  def info(*) = nil
  def log_exception(*) = nil
  def summarize(*) = []
end
