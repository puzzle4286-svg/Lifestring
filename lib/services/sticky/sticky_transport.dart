import 'sticky_protocol.dart';

/// One open link to a Sticky: messages in, messages out.
abstract class StickyTransport {
  /// Messages from the Sticky, decoded. Ends when the link drops.
  Stream<StickyMessage> get messages;

  Future<void> send(StickyMessage message);

  Future<void> close();
}

/// Finds a Sticky and opens a [StickyTransport] to it; throws [StickyUnavailable] if none is reachable.
abstract class StickyConnector {
  Future<StickyTransport> connect();
}

class StickyUnavailable implements Exception {
  const StickyUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}
