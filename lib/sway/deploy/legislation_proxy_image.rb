# frozen_string_literal: true

require "digest"
require_relative "image_builder"

module Sway
  module Deploy
    # @lat: [[deploy-configuration#Legislation proxy image]]
    module LegislationProxyImage
      CONTEXT = File.expand_path("../../../deploy/egress", __dir__.to_s)

      def self.image
        digest = Digest::SHA256.new
        ["Dockerfile", *Dir.glob("proxy_dial*.go", base: CONTEXT)].each do |name|
          digest << name << "\0" << Digest::SHA256.file(File.join(CONTEXT, name)).digest
        end
        "#{SwayDeployConfig.fetch("SWAY_REGISTRY")}/sway-egress:#{digest.hexdigest}"
      end

      def self.run(no_build:, out: $stdout)
        return 0 if SwayDeployConfig["SWAY_MULLVAD_EXIT_NODE"].to_s.strip.empty?

        reference = image
        builder = ["--builder", ImageBuilder::BUILDER_NAME]
        check = Command.run(["docker", "buildx", "imagetools", "inspect", *builder, reference], timeout: 60)
        if check.success?
          out.write("deploy.sh -> using published #{reference}\n")
          return 0
        end
        if check.timed_out? || !check.output.include?("#{reference}: not found")
          out.write("deploy.sh -> cannot inspect #{reference}\n#{check.output}\n")
          return 1
        end
        if no_build
          out.write("deploy.sh -> missing #{reference}. Rerun without --no-build.\n")
          return 1
        end

        out.write("deploy.sh -> publishing #{reference}\n")
        build = Command.run(
          ["docker", "buildx", "build", *builder, "--platform", "linux/arm64", "--push", "--tag", reference, CONTEXT],
          timeout: 1800, echo_to: out
        )
        build.success? ? 0 : (build.exit_status || 1)
      end
    end
  end
end
