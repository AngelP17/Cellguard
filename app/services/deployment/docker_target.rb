# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"

module Deployment
  class Error < StandardError; end

  # Disposable local container. The image is imported from the host busybox
  # binary so the proof does not pull from a registry or use paid infrastructure.
  class DockerTarget
    IMAGE = "cellguard-deploy:local"
    REVISION_FORMAT = /\A[A-Za-z0-9][A-Za-z0-9._-]{0,62}\z/

    def self.ensure_local_image!
      return IMAGE if system("docker", "image", "inspect", IMAGE, out: File::NULL, err: File::NULL)

      busybox = "/bin/busybox"
      raise Error, "busybox is required at #{busybox} to build the disposable deploy image" unless File.executable?(busybox)

      Dir.mktmpdir("cellguard-image") do |dir|
        destination = File.join(dir, "busybox")
        FileUtils.cp(busybox, destination)
        File.chmod(0o755, destination)
        tar, status = Open3.capture2("tar", "-C", dir, "-cf", "-", "busybox")
        raise Error, "failed to pack the disposable image" unless status.success?

        tar.force_encoding(Encoding::ASCII_8BIT)
        _out, import = Open3.capture2("docker", "import", "-", IMAGE, stdin_data: tar)
        raise Error, "docker import failed" unless import.success?
      end
      IMAGE
    end

    def initialize(name:)
      @name = name
      @state_path = Rails.root.join("tmp/deployments/#{name}.json")
    end

    def current_revision
      read_history.last
    end

    def apply!(revision)
      validate!(revision)
      start!(revision)
      history = read_history
      history << revision
      write_history(history)
      revision
    end

    def rollback!
      history = read_history
      raise Error, "no previous revision to restore" if history.size < 2

      restored = history[-2]
      start!(restored)
      history.pop
      write_history(history)
      restored
    end

    def remove!
      Open3.capture3("docker", "rm", "-f", @name)
      write_history([])
    end

    def container_id
      inspect_format("{{.Id}}")
    end

    def running_revision
      inspect_format('{{index .Config.Labels "cellguard.revision"}}')
    end

    def running?
      inspect_format("{{.State.Running}}") == "true"
    end

    private

    def validate!(revision)
      raise Error, "revision #{revision.inspect} is not a deployable token" unless revision.match?(REVISION_FORMAT)
    end

    def start!(revision)
      self.class.ensure_local_image!
      Open3.capture3("docker", "rm", "-f", @name)
      _out, status = Open3.capture2(
        "docker", "run", "-d",
        "--name", @name,
        "--label", "cellguard.managed=true",
        "--label", "cellguard.revision=#{revision}",
        IMAGE,
        "/busybox", "sleep", "300"
      )
      raise Error, "docker run failed for #{revision}" unless status.success?
    end

    def inspect_format(template)
      out, status = Open3.capture2("docker", "inspect", "-f", template, @name)
      raise Error, "container #{@name} is not running" unless status.success?

      out.strip
    end

    def read_history
      return [] unless @state_path.file?

      JSON.parse(@state_path.read).fetch("history")
    end

    def write_history(history)
      FileUtils.mkdir_p(@state_path.dirname)
      @state_path.write(JSON.generate({ "history" => history }))
    end
  end
end
