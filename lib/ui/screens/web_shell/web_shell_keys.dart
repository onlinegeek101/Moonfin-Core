import 'package:flutter/services.dart';

/// Remote keys that reach Flutter instead of the WebView go to the page as
/// ordinary key events with these `key` values.
final Map<LogicalKeyboardKey, String> webShellForwardedKeys = {
  LogicalKeyboardKey.arrowUp: 'ArrowUp',
  LogicalKeyboardKey.arrowDown: 'ArrowDown',
  LogicalKeyboardKey.arrowLeft: 'ArrowLeft',
  LogicalKeyboardKey.arrowRight: 'ArrowRight',
  LogicalKeyboardKey.select: 'Enter',
  LogicalKeyboardKey.enter: 'Enter',
  LogicalKeyboardKey.numpadEnter: 'Enter',
  LogicalKeyboardKey.gameButtonA: 'Enter',
  LogicalKeyboardKey.space: ' ',
  LogicalKeyboardKey.contextMenu: 'ContextMenu',
  LogicalKeyboardKey.mediaPlayPause: 'MediaPlayPause',
  LogicalKeyboardKey.mediaPlay: 'MediaPlay',
  LogicalKeyboardKey.mediaPause: 'MediaPause',
  LogicalKeyboardKey.mediaStop: 'MediaStop',
  LogicalKeyboardKey.mediaFastForward: 'MediaFastForward',
  LogicalKeyboardKey.mediaRewind: 'MediaRewind',
  LogicalKeyboardKey.mediaTrackNext: 'MediaTrackNext',
  LogicalKeyboardKey.mediaTrackPrevious: 'MediaTrackPrevious',
  LogicalKeyboardKey.channelUp: 'PageUp',
  LogicalKeyboardKey.channelDown: 'PageDown',
};
