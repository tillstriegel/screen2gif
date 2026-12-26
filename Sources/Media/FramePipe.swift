import Foundation

/// A blocked encoder must not prevent cancellation. Disable SIGPIPE only for
/// this file descriptor so a failed child process cannot close the app.
final class FramePipe {
    struct Closed: Error {}

    let pipe = Pipe()
    private var writer: FileHandle { pipe.fileHandleForWriting }

    init() throws {
        let fd = writer.fileDescriptor
        guard fcntl(fd, F_SETNOSIGPIPE, 1) != -1, fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else {
            throw MediaError("Cannot create the video stream.")
        }
    }

    func close() { try? writer.close() }

    func write(_ source: UnsafeRawPointer, count: Int) throws {
        let fd = writer.fileDescriptor
        var position = 0
        var deadline = ContinuousClock.now + .seconds(30)
        while position < count {
            try Task.checkCancellation()
            let size = Darwin.write(fd, source + position, count - position)
            if size > 0 {
                position += size
                deadline = .now + .seconds(30)
            } else if errno == EAGAIN {
                guard ContinuousClock.now < deadline else { throw FFmpeg.Failure("FFmpeg stopped accepting frames.") }
                var item = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                guard poll(&item, 1, 50) >= 0 || errno == EINTR else {
                    throw MediaError("Cannot send the video frame.")
                }
            } else if errno != EINTR {
                throw Closed()
            }
        }
    }
}
