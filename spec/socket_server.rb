# frozen_string_literal: true

require "socket"

# Answers each request with the block's String; nil drops the connection.
class SocketServer
  attr_reader :requests, :url

  def initialize(&answer)
    @answer = answer
    # [connection number, "METHOD path"] for every request that arrived.
    @requests = []
    @server = TCPServer.new("127.0.0.1", 0)
    @url = "http://127.0.0.1:#{@server.addr[1]}"
    @thread = Thread.new { accept }
  end

  def close
    @thread.kill
    @server.close
  end

  private

  def accept
    number = 0
    loop do
      socket = @server.accept
      number += 1
      Thread.new(socket, number) { |connection, id| serve(connection, id) }
    end
  end

  def serve(socket, number)
    while (line = socket.gets)
      length = 0
      while (header = socket.gets.to_s.strip) && !header.empty?
        length = header.split(":")[1].to_i if header.downcase.start_with?("content-length:")
      end
      socket.read(length)
      @requests << [number, line.split[0, 2].join(" ")]
      answer = @answer.call(@requests.size)
      break if answer.nil?

      socket.write(answer)
      break if answer.include?("Content-Length: 100")
    end
  ensure
    socket.close
  end
end
