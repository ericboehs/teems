# frozen_string_literal: true

module Teems
  module Services
    # Attachments saved when short IDs had 8 digits, under <folder>/attachments/<8 digits>/.
    # A file is moved only when it has the attachment's name and size, and the index knows this
    # message and no other with those 8 digits. Anything else stays where it is.
    class MailOldAttachments
      DIGITS = 8

      def initialize(store:, folder_path:, message:)
        @store = store
        @folder_path = folder_path
        @message = message
      end

      # Moves the file saved for path (in the message's current folder) there, if there is one;
      # true when it did
      def move?(path, size)
        old = File.join(dir, File.basename(path))
        return false unless size && File.size?(old) == size && File.file?(old) && !File.exist?(path) && sole_owner?

        FileUtils.mkdir_p(File.dirname(path), mode: 0o700)
        File.rename(old, path)
        Dir.rmdir(dir) if Dir.empty?(dir)
        true
      end

      private

      def prefix = @message.short_id[0, DIGITS]

      def dir = File.join(@store.folder_dir(@folder_path), 'attachments', prefix)

      def sole_owner?
        ids = @store.load_index(@folder_path).keys
        ids.select { |id| Models::MailMessage.short_id(id).start_with?(prefix) } == [@message.id]
      end
    end
  end
end
