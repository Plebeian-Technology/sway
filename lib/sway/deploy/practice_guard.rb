# frozen_string_literal: true

require "yaml"
require_relative "command"

module Sway
  module Deploy
    # @lat: [[deploy-rehearsal#Why a practice run cannot land on the machine serving the public]]
    class PracticeGuard
      DEFAULT_TIMEOUT = 60
      BANNER_RULE = "#############################################################################"
      STORAGE_VOLUME_SUFFIX = %r{:/rails/storage\z}

      def self.run(target, out: $stdout, err: $stderr, timeout: DEFAULT_TIMEOUT)
        new(target, out: out, err: err, timeout: timeout).run
      end

      def initialize(target, out: $stdout, err: $stderr, timeout: DEFAULT_TIMEOUT)
        raise ArgumentError, "timeout must be a non-negative Numeric" unless valid_timeout?(timeout)

        @target = target
        @out = out
        @err = err
        @timeout = timeout
      end

      def run
        target = @target
        return 0 if target.nil? || target == ""

        @out.write("deploy.sh -> Checking that '#{target}' is not the machine serving the public\n")

        live = run_kamal(["kamal", "config"])
        unless live.success?
          write_production_read_error(live.output)
          return 1
        end

        practice = run_kamal(["kamal", "config", "-d", target])
        unless practice.success?
          write_target_read_error(target, practice.output)
          return 1
        end

        clash = find_clash(parse_config(live.output), parse_config(practice.output))
        if clash.empty?
          @out.write(success_banner(target))
          0
        else
          @err.write(stopped_banner(target, clash))
          1
        end
      end

      private

      def valid_timeout?(value)
        return false unless value.is_a?(Numeric) && !value.is_a?(Complex) && value >= 0

        seconds = Float(value)
        !seconds.nil? && seconds.finite?
      end

      def run_kamal(argv)
        Command.run(argv, timeout: @timeout)
      rescue Errno::ENOENT, Errno::EACCES => e
        Command::Result.new(exit_status: 127, timed_out: false, output: e.message)
      end

      def parse_config(text)
        parsed = YAML.safe_load(text, permitted_classes: [Symbol], aliases: true)
        parsed.is_a?(Hash) ? parsed : {}
      end

      def find_clash(live, practice)
        shared_machines = config_values(live, :hosts) & config_values(practice, :hosts)
        shared_storage = storage_volumes(live) & storage_volumes(practice)

        parts = [] #: Array[String]
        parts << "the machine #{shared_machines.join(", ")}" unless shared_machines.empty?
        unless shared_storage.empty?
          folders = shared_storage.map { |volume| volume.split(":").first.to_s }
          parts << "the storage folder #{folders.join(", ")}"
        end
        parts.join(" and ")
      end

      def config_values(config, key)
        raw = config.key?(key) ? config[key] : config[key.to_s]
        Array(raw).compact.map(&:to_s)
      end

      def storage_volumes(config)
        config_values(config, :volume_args).grep(STORAGE_VOLUME_SUFFIX)
      end

      def write_production_read_error(output)
        @err.write("deploy.sh: could not read the production settings, so the check below\n")
        @err.write("           cannot be made. Stopping rather than guessing.\n")
        write_indented_output(output)
      end

      def write_target_read_error(target, output)
        @err.write("deploy.sh: could not read the settings for '#{target}'.\n")
        write_indented_output(output)
      end

      def write_indented_output(output)
        utf8_lines(output).each do |line|
          @err.write("    #{line}\n")
        end
      end

      def utf8_lines(output)
        text = output.dup.force_encoding(Encoding::UTF_8)
        normalized = text.valid_encoding? ? text : text.scrub
        normalized.lines(chomp: true)
      end

      def stopped_banner(target, clash)
        <<~STOPPED

          #{BANNER_RULE}
          deploy.sh -> STOPPED. '#{target}' is not a separate machine.
          #{BANNER_RULE}

            It shares #{clash} with the deploy that serves the public.

            Going on would start a second app beside the live one, on the same
            database file. A container runs migrations and seeds as it starts, so
            the live database would be written by two programs at once.

            Point the practice settings at a different machine with its own disk,
            then run this again. See deploy/config/sway.env.example.

        STOPPED
      end

      def success_banner(target)
        <<~BANNER
            ok: a different machine and a different storage folder

          #{BANNER_RULE}
          deploy.sh -> PRACTICE RUN on '#{target}' — production is not touched
          #{BANNER_RULE}
            Skipping the release tag, the accessory restarts, and the Litestream
            keyfile push. All three act on production.
        BANNER
      end
    end
  end
end
