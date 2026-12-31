# frozen_string_literal: true

require "socket"
require "json"

# A hub that misbehaves, on a real loopback socket, so Studio::ToolSession runs
# its real Net::HTTP path against the failures a live hub has: one that takes the
# request and says nothing, one that drips its answer a byte at a time, one that
# resets the connection, and one that answers an error or a body that is not
# JSON. No outside network.
#
#   hub = ToolSessionFakeHub.start
#   hub.answer(200, { "active" => true, ... })   # a healthy hub (the default is 500)
#   hub.answer(429, "slow down")
#   hub.silent!                                  # reads the request, never answers
#   hub.drip!(every: 0.2)                        # one body byte every 0.2 s
#   hub.drip!(every: 0.2, part: :headers)        # one header byte every 0.2 s
#   hub.reset!                                   # RST after the request
#   hub.calls                                    # requests received so far
#   hub.bodies                                   # their parsed JSON bodies
#   hub.stop
class ToolSessionFakeHub
  attr_reader :port

  def self.start = new.tap(&:start)

  def initialize
    @mode = [:answer, 500, "down"]
    @lock = Mutex.new
    @bodies = []
    @workers = []
    @sockets = []
  end

  def url = "http://127.0.0.1:#{port}"

  def answer(status, body) = set([:answer, status, body])
  def silent! = set([:silent])
  def drip!(every:, part: :body) = set([:drip, every, part])
  def reset! = set([:reset])

  def calls = @lock.synchronize { @bodies.size }
  def bodies = @lock.synchronize { @bodies.dup }

  def start
    @server = TCPServer.new("127.0.0.1", 0)
    @port = @server.addr[1]
    @acceptor = Thread.new do
      loop do
        client = @server.accept
        worker = Thread.new(client) { |socket| serve(socket) }
        @lock.synchronize do
          @sockets << client
          @workers << worker
        end
      rescue IOError, Errno::EBADF
        break
      end
    end
    self
  end

  def stop
    @server&.close
    @acceptor&.join(1)
    workers, sockets = @lock.synchronize { [@workers.dup, @sockets.dup] }
    workers.each(&:kill)
    sockets.each { |socket| socket.close rescue nil }
  end

  private

  def set(mode)
    @lock.synchronize { @mode = mode }
    self
  end

  def serve(socket)
    body = read_request(socket)
    mode = @lock.synchronize do
      @bodies << body
      @mode
    end
    case mode.first
    when :silent then sleep
    when :reset
      socket.setsockopt(Socket::SOL_SOCKET, Socket::SO_LINGER, [1, 0].pack("ii"))
    when :drip then drip(socket, every: mode[1], part: mode[2])
    else respond(socket, mode[1], mode[2])
    end
  rescue StandardError
    nil
  ensure
    socket.close rescue nil
  end

  def read_request(socket)
    socket.gets
    length = 0
    while (header = socket.gets) && header != "\r\n"
      name, value = header.split(":", 2)
      length = value.to_i if name.strip.casecmp?("content-length")
    end
    raw = length.positive? ? socket.read(length) : ""
    JSON.parse(raw)
  rescue JSON::ParserError
    nil
  end

  def respond(socket, status, body)
    text = body.is_a?(String) ? body : JSON.generate(body)
    socket.write("HTTP/1.1 #{status} X\r\nContent-Type: application/json\r\n" \
                 "Content-Length: #{text.bytesize}\r\nConnection: close\r\n\r\n#{text}")
  end

  # A byte, a pause, a byte: every single read succeeds, so a per-read timeout
  # never fires. Only a total deadline ends it.
  def drip(socket, every:, part:)
    head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 4000\r\nConnection: close\r\n\r\n"
    if part == :headers
      head.each_char { |char| socket.write(char); sleep every }
    else
      socket.write(head)
    end
    4000.times { socket.write(" "); sleep every }
  end
end
