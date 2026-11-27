# frozen_string_literal: true

require "shellwords"

module Sway
  module Deploy
    class KamalEnv
      DEFAULT_PATH = ".env.kamal"
      VALID_KEY_PATTERN = /\A[A-Za-z_][A-Za-z0-9_]*\z/

      class << self
        def parse(path = DEFAULT_PATH)
          values = {} #: Hash[String, String]
          File.readlines(path, chomp: true).each do |line|
            stripped = line.strip
            next if stripped.empty? || stripped.start_with?("#")

            stripped = stripped.sub(/\Aexport\s+/, "")
            name, separator, raw = stripped.partition("=")
            next if separator.empty?

            values[name.strip] = unquote(raw.strip)
          end
          values
        end

        def to_shell_assignments(values)
          values.map do |key, value|
            raise ArgumentError, "Invalid environment variable name: #{key.inspect}" unless VALID_KEY_PATTERN.match?(key)

            "export #{key}=#{Shellwords.escape(value)}\n"
          end.join
        end

        def run(path: DEFAULT_PATH, out: $stdout, err: $stderr)
          assignments = to_shell_assignments(parse(path))
          out.write(assignments)
          0
        rescue SystemCallError, ArgumentError => e
          err.write("kamal_env: #{e.message}\n")
          1
        end

        private

        def unquote(value)
          return value.delete_prefix('"').delete_suffix('"') if value.length >= 2 && value.start_with?('"') && value.end_with?('"')
          return value.delete_prefix("'").delete_suffix("'") if value.length >= 2 && value.start_with?("'") && value.end_with?("'")

          value
        end
      end
    end
  end
end
