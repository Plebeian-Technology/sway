# frozen_string_literal: true

require "json"
require "optparse"

module SwayApiClient
  # @lat: [[use-the-sway-api-cli]]
  class CLI
    USAGE = <<~TEXT
      Usage: sway-api [--pretty] COMMAND [options]

      Commands:
        pdf-extraction [--time-range ID] [--extractor NAME]
        pipeline-runs
        pipeline-status
        get PATH

      Run sway-api COMMAND --help for the options of one command.
      Reads SWAY_API_KEY and SWAY_API_BASE_URL from the environment.
    TEXT
    COMMANDS = ["pdf-extraction", "pipeline-runs", "pipeline-status", "get"].freeze
    EXIT_CODES = {
      ConfigurationError => 3,
      UnauthorizedError => 3,
      ForbiddenError => 3,
      RateLimitedError => 4,
      NetworkError => 5,
      ServerError => 5
    }.freeze

    def initialize(argv, stdout:, stderr:, client: nil)
      @argv = argv
      @stdout = stdout
      @stderr = stderr
      @client = client
      @pretty = false
      @help = false
    end

    def run
      arguments = global_parser.order(@argv)
      return print_help(global_parser) if @help

      command = arguments.shift
      return usage_error("missing command") if command.nil?
      return usage_error("unknown command: #{command}") unless COMMANDS.include?(command)

      options = {}
      parser = command_parser(command, options)
      arguments = parser.parse(arguments)
      return print_help(parser) if @help

      path = arguments.shift if command == "get"
      return usage_error("get needs a PATH") if command == "get" && path.nil?
      return usage_error("unexpected argument: #{arguments.first}") unless arguments.empty?

      print_json(call(command, options, path))
      0
    rescue OptionParser::ParseError => e
      usage_error(e.message)
    rescue ArgumentError => e
      print_error(e.message)
      2
    rescue Error => e
      print_error(error_message(e))
      EXIT_CODES.fetch(e.class, 1)
    end

    private

    def global_parser
      @global_parser ||= OptionParser.new(USAGE) do |parser|
        add_common_options(parser)
      end
    end

    def command_parser(command, options)
      OptionParser.new("Usage: sway-api #{command}#{" PATH" if command == "get"} [options]") do |parser|
        if command == "pdf-extraction"
          parser.on("--time-range ID", "Time range to report, for example 30d") { |value| options[:time_range] = value }
          parser.on("--extractor NAME", "Extractor to report on, for example MupdfExtractor") { |value| options[:extractor] = value }
        end
        add_common_options(parser)
      end
    end

    def add_common_options(parser)
      parser.on("--pretty", "Print indented JSON") { @pretty = true }
      parser.on("-h", "--help", "Print this help") { @help = true }
    end

    def call(command, options, path)
      case command
      when "pdf-extraction" then api_client.pdf_extraction(time_range: options[:time_range], extractor: options[:extractor])
      when "pipeline-runs" then api_client.pipeline_runs
      when "pipeline-status" then api_client.pipeline_status
      else api_client.get(path.to_s)
      end
    end

    def api_client
      @client ||= Client.from_env
    rescue ArgumentError => e
      raise ConfigurationError, e.message
    end

    def print_json(result)
      @stdout.puts(@pretty ? JSON.pretty_generate(result) : JSON.generate(result))
    end

    def print_help(parser)
      @stdout.puts(parser.help)
      0
    end

    def usage_error(message)
      print_error(message)
      @stderr.puts(USAGE)
      2
    end

    def print_error(message)
      @stderr.puts("sway-api: #{message}")
    end

    def error_message(error)
      return error.message unless error.is_a?(RateLimitedError) && error.retry_after

      "#{error.message} (retry after #{error.retry_after} seconds)"
    end
  end
end
