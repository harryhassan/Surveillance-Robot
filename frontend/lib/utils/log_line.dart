enum LogLevel { debug, info, warn, error, launcher, input, plain }

final _ansi = RegExp(r'\x1B\[[0-9;?]*[ -/]*[@-~]');

/// Remove terminal colour codes (Gazebo and some ROS tools still emit them).
String stripAnsi(String s) => s.contains('\x1B') ? s.replaceAll(_ansi, '') : s;

// ROS:    "[INFO] [launch]: …"   "[gzserver-1] [WARN] [1700.1] [node]: …"
// Gazebo: "[Err] [Server.cc:…]"  "[Wrn] …"  "[Msg] …"  "[Dbg] …"
final _level = RegExp(
    r'\[(DEBUG|INFO|WARN|WARNING|ERROR|FATAL|Dbg|Msg|Wrn|Err)\]');

LogLevel classifyLine(String line) {
  if (line.startsWith('[LAUNCHER]')) {
    return line.contains('ERROR') ? LogLevel.error : LogLevel.launcher;
  }
  if (line.startsWith('> ')) return LogLevel.input;
  final m = _level.firstMatch(line);
  if (m != null) {
    return switch (m.group(1)) {
      'DEBUG' || 'Dbg' => LogLevel.debug,
      'INFO' || 'Msg' => LogLevel.info,
      'WARN' || 'WARNING' || 'Wrn' => LogLevel.warn,
      _ => LogLevel.error, // ERROR, FATAL, Err
    };
  }
  // Python crashes from teammates' nodes have no ROS level tag.
  if (line.startsWith('Traceback (most recent call last)') ||
      RegExp(r'^\w*(Error|Exception): ').hasMatch(line)) {
    return LogLevel.error;
  }
  return LogLevel.plain;
}
