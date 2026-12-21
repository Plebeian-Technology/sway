# frozen_string_literal: true

require "base64"
require "digest"
require "json"
require "openssl"
require "time"
require "uri"

module Legislation
  module Exchange
    # @lat: [[bill-exchange#Public bill exchange]]
    class Batch
      FORMAT = "sway-public-bills-v1"
      DERIVED = %w[summary positions].freeze
      KINDS = (%w[pdf text parsed_text diff hearing] + DERIVED).freeze
      FIELDS = %w[jurisdiction session number source revision title provenance versions files].freeze
      DIGEST = /\A[0-9a-f]{64}\z/
      TOKEN = /\A[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,127}\z/
      MAX_MANIFEST = 1_048_576
      MAX_BATCH = 128 * 1024 * 1024
      MAX_FILE = 32 * 1024 * 1024

      def initialize(jurisdiction:, session:, sources:, versions:, publisher:)
        @scope = {"jurisdiction" => jurisdiction, "session" => session}
        @sources = sources
        @versions = versions
        @publisher = publisher
        check(TOKEN.match?(publisher) && sources.is_a?(Array) && !sources.empty?)
      end

      def self.descriptor(entry)
        entry.merge("files" => entry.fetch("files").transform_values do |bytes|
          {"size" => bytes.bytesize, "sha256" => Digest::SHA256.hexdigest(bytes)}
        end)
      end

      def self.approval(entry)
        Digest::SHA256.hexdigest(JSON.generate(descriptor(entry)))
      end

      def self.input_digest(entry, kind)
        base = descriptor(entry).except("inputs", "verified_at")
        base["files"] = base.fetch("files").except(*DERIVED).sort.to_h
        base["versions"] = base.fetch("versions").except(*(DERIVED - [kind])).sort.to_h
        Digest::SHA256.hexdigest(JSON.generate([kind, base.sort.to_h]))
      end

      def publish(entries, writer:, signing_key:, approved:, created_at: Time.now.utc)
        check(signing_key.oid == "ED25519")
        check(entries.is_a?(Array) && entries.size.between?(1, 500))
        entries = entries.map do |entry|
          entry.merge("files" => entry.fetch("files").transform_values { |bytes| bytes.dup.freeze })
        end
        records = entries.map { |entry| Batch.descriptor(entry) }
        validate(records)
        check(approved.sort == records.map { |record| Digest::SHA256.hexdigest(JSON.generate(record)) }.sort)
        entries.each do |entry|
          entry.fetch("files").each { |kind, bytes| validate_content(kind, bytes) }
          check(eligible(entry, entry.fetch("versions")) == entry)
        end
        body = JSON.generate([FORMAT, @publisher, created_at.getutc.iso8601, records])
        signature = Base64.strict_encode64(signing_key.sign(nil, body))
        envelope = JSON.generate([body, signature])
        check(envelope.bytesize <= MAX_MANIFEST)
        id = Digest::SHA256.hexdigest(envelope)
        uploaded = {}
        entries.each do |entry|
          entry.fetch("files").each_value do |bytes|
            hash = Digest::SHA256.hexdigest(bytes)
            uploaded[hash] ||= put(writer, "blobs/#{hash}", bytes)
          end
        end
        put(writer, "manifests/#{id}.json", envelope)
        id
      end

      def import(id, reader:, public_key:, catalog:, dry_run: true, now: Time.now.utc)
        check([true, false].include?(dry_run))
        entries = verify(id, reader: reader, public_key: public_key, now: now, timestamp: true)
        catalog.apply(entries, dry_run: dry_run)
      end

      def verify(id, reader:, public_key:, now: Time.now.utc, timestamp: false)
        check(DIGEST.match?(id) && public_key.oid == "ED25519")
        check(public_only?(public_key))
        envelope = reader.read("manifests/#{id}.json", MAX_MANIFEST)
        check(envelope.bytesize <= MAX_MANIFEST && Digest::SHA256.hexdigest(envelope) == id)
        signed = JSON.parse(envelope)
        check(signed.is_a?(Array) && signed.size == 2)
        body, signature = signed
        check(public_key.verify(nil, Base64.strict_decode64(signature), body))
        manifest = JSON.parse(body)
        check(manifest.is_a?(Array) && manifest.size == 4)
        format, publisher, created, records = manifest
        check(format == FORMAT && publisher == @publisher)
        check((now - Time.iso8601(created)).between?(0, 86_400))
        validate(records)
        cache = {}
        records.map do |entry|
          files = entry.fetch("files").transform_values do |info|
            hash = info.fetch("sha256")
            bytes = cache[hash] ||= reader.read("blobs/#{hash}", info.fetch("size"))
            check(bytes.bytesize == info.fetch("size") && Digest::SHA256.hexdigest(bytes) == hash)
            bytes.dup
          end
          files.each { |kind, bytes| validate_content(kind, bytes) }
          record = eligible(entry.merge("files" => files), @versions)
          timestamp ? record.merge("verified_at" => Time.iso8601(created)) : record
        end
      end

      private

      def public_only?(key)
        key.private_to_der
        false
      rescue OpenSSL::PKey::PKeyError
        true
      end

      def check(valid)
        raise ArgumentError, "Rejected bill exchange batch" unless valid
      end

      def put(writer, path, bytes)
        check(%i[created exists].include?(writer.create(path, bytes)))
        true
      end

      def validate(records)
        check(records.is_a?(Array) && records.size.between?(1, 500))
        total = 0
        records.each do |entry|
          check(entry.is_a?(Hash) && (entry.keys - ["inputs"]).sort == FIELDS.sort)
          check(entry.slice(*@scope.keys) == @scope)
          check(entry["revision"].is_a?(Integer) && entry["revision"].positive?)
          check(entry["session"].is_a?(String) && entry["session"].match?(/\A[A-Za-z0-9][A-Za-z0-9 ._:-]{0,127}\z/))
          %w[number jurisdiction].each { |k| check(entry[k].is_a?(String) && TOKEN.match?(entry[k])) }
          check(entry["title"].is_a?(String) && entry["title"].match?(/\A[^[:cntrl:]]{1,512}\z/))
          check(%w[official public-reader].include?(entry["provenance"]))
          check(entry["source"].is_a?(String) && entry["source"].bytesize <= 2048)
          url = URI.parse(entry.fetch("source"))
          check(url.is_a?(URI::HTTPS) && @sources.include?(url.host) && url.port == 443 && !url.userinfo && !url.fragment)
          check(!url.query || URI.decode_www_form(url.query).all? { |k, v| %w[ID GUID M].include?(k) && TOKEN.match?(v) })
          versions = entry.fetch("versions")
          check(versions.is_a?(Hash) && versions.key?("extract") && (versions.keys - %w[extract parse diff summary positions]).empty?)
          check(versions.values.all? { |value| value.is_a?(String) && TOKEN.match?(value) })
          files = entry.fetch("files")
          check(files.is_a?(Hash) && (files.keys - KINDS).empty? && files.keys.intersect?(%w[text pdf]))
          inputs = entry.fetch("inputs", {})
          check(inputs.is_a?(Hash) && inputs.keys.sort == (files.keys & DERIVED).sort)
          check(inputs.keys.all? { |kind| versions.key?(kind) && DIGEST.match?(inputs[kind]) })
          files.each_value do |info|
            check(info.is_a?(Hash) && info.keys.sort == %w[sha256 size] && DIGEST.match?(info["sha256"]))
            check(info["size"].is_a?(Integer) && info["size"].between?(1, MAX_FILE))
            total += info["size"]
          end
        end
        check(total <= MAX_BATCH && records.map { |entry| entry["number"].upcase }.uniq.size == records.size)
      end

      def validate_content(kind, bytes)
        if kind == "pdf"
          check(bytes.start_with?("%PDF-") && bytes.b.rstrip.end_with?("%%EOF"))
        else
          check(bytes.dup.force_encoding("UTF-8").valid_encoding? && !bytes.include?("\0"))
        end
      end

      def eligible(entry, versions)
        DERIVED.each do |kind|
          next unless entry.fetch("files").key?(kind)
          relevant = entry.fetch("versions").except(*(DERIVED - [kind]))
          next if versions.except(*(DERIVED - [kind])) == relevant && entry.fetch("inputs")[kind] == Batch.input_digest(entry, kind)

          entry = entry.merge("files" => entry.fetch("files").except(kind), "inputs" => entry.fetch("inputs").except(kind))
        end
        entry
      end
    end
  end
end
