module FoundationModel
  class UnavailableError < StandardError; end
  class GenerationError < RuntimeError; end
  class TimeoutError < GenerationError; end

  def self.ensure_available
    reason = _availability_reason
    unless reason.nil?
      raise UnavailableError, "Apple Intelligence unavailable: #{reason}"
    end
  end

  # Fail fast if Apple Intelligence is not available, then send the prompt to
  # the on-device model and return its reply as a String.
  def self.generate(prompt)
    Session.new.respond(prompt)
  end

  class Session
    POLL_MS = 20

    def initialize(instructions: nil)
      FoundationModel.ensure_available
      _open(instructions)
      @asking = false
    end

    def respond(prompt, timeout_ms: nil)
      ask(prompt, nil, timeout_ms)
    end

    def choose(prompt, fields, timeout_ms: nil)
      spec = []
      fields.each do |name, kind|
        spec << (kind.is_a?(Array) ? "#{name}\tenum\t#{kind.join("\t")}" : "#{name}\ttext\t#{kind}")
      end
      result = {}
      ask(prompt, spec.join("\n"), timeout_ms).split("\n").each do |line|
        name, value = line.split("\t", 2)
        result[name] = value || ""
      end
      result
    end

    private

    def ask(prompt, spec, timeout_ms)
      sleep_ms POLL_MS while @asking
      @asking = true
      begin
        _start(prompt, spec, timeout_ms || 0)
        reply
      ensure
        @asking = false
      end
    end

    def reply
      while (text = _poll).nil?
        sleep_ms POLL_MS
      end
      text
    end
  end
end
