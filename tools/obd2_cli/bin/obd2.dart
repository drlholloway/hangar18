import 'dart:io';

import 'package:obd2_cli/obd2_cli.dart';

Future<void> main(List<String> args) async {
  exitCode = await runCli(args);
}
