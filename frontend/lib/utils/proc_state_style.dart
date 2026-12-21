import 'package:flutter/material.dart';
import '../services/wsl_service.dart';

/// Dot colour + label for a launcher process state (Launcher and Status tabs).
(Color, String) procStateStyle(ProcState s) => switch (s) {
      ProcState.running => (Colors.green, 'Running'),
      ProcState.starting => (Colors.amber, 'Starting…'),
      ProcState.stopping => (Colors.amber, 'Stopping…'),
      ProcState.failed => (Colors.red, 'Failed (see log)'),
      ProcState.external => (Colors.lightBlue, 'Running (detected in WSL)'),
      ProcState.stopped => (Colors.grey, 'Stopped'),
    };
