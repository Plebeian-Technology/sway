# frozen_string_literal: true

module Sway
  module Deploy
    # @lat: [[deploy-rehearsal#Why a practice run cannot land on the machine serving the public]]
    class TargetCheck
      TARGET_FILE_PATTERN = /\Adeploy\.(.+)\.yml\z/

      def self.run(target, config_dir: File.join(Dir.pwd, "config"), err: $stderr)
        new(target, config_dir: config_dir, err: err).run
      end

      def initialize(target, config_dir: File.join(Dir.pwd, "config"), err: $stderr)
        @target = target
        @config_dir = config_dir
        @err = err
      end

      def run
        target = @target
        return 0 if target.nil? || target == ""
        return 0 if File.file?(File.join(@config_dir, "deploy.#{target}.yml"))

        @err.write("deploy.sh: no config/deploy.#{target}.yml, so '--target #{target}' has nothing to read.\n")

        available = available_targets
        if available.empty?
          @err.write("           There are no practice machines. Sway has one machine and\n")
          @err.write("           it serves the public, so every deploy goes there.\n")
        else
          @err.write("           Available targets:\n")
          available.each { |name| @err.write("             #{name}\n") }
        end
        1
      end

      private

      def available_targets
        return [] unless Dir.exist?(@config_dir)

        Dir.children(@config_dir).filter_map do |entry|
          match = TARGET_FILE_PATTERN.match(entry)
          next unless match

          name = match[1]
          next if name.nil? || !File.file?(File.join(@config_dir, entry))

          name
        end.sort
      end
    end
  end
end
