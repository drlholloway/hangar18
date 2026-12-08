/// What may be sent to the adapter. Hangar 18 is a logger: it reads, it never
/// changes the car or the adapter's stored configuration.
library;

import 'hex.dart';

/// Thrown before a forbidden command reaches a link.
class CommandPolicyError extends Error {
  CommandPolicyError(this.command, this.reason);
  final String command;
  final String reason;

  @override
  String toString() => 'CommandPolicyError: "$command" $reason';
}

/// Diagnostic services that only read: live data, freeze frame, stored /
/// pending / permanent codes, monitor results, vehicle information.
///
/// Deliberately absent: 04 (clears codes and readiness monitors), 08
/// (actuator control) and every UDS service from 0x10 up (sessions, resets,
/// security access, writes, routines, flashing).
const readOnlyServices = {
  0x01, 0x02, 0x03, 0x05, 0x06, 0x07, 0x09, 0x0A,
  // UDS ReadDataByIdentifier: manufacturer-specific values, one identifier
  // at a time. The only service above 0x0A that is allowed.
  0x22, //
};

/// Service 04, "clear diagnostic information". [checkCommand] refuses it:
/// it goes out only through the channel's dedicated clear-codes call, which
/// the app reaches only after the user has confirmed.
const clearCodesCommand = '04';

/// AT commands the app may send. Anything that writes the adapter's EEPROM
/// (PP, SD, @3), changes its baud rate (BRD, BRT) or makes it transmit on
/// its own (WM, SW, MA and friends) is not here.
final _allowedAt = [
  RegExp(r'^ATZ$'), // reset
  RegExp(r'^ATWS$'), // warm start
  RegExp(r'^ATD$'), // defaults
  RegExp(r'^ATI$'), // version
  RegExp(r'^AT@[12]$'), // device description / identifier (read)
  RegExp(r'^ATE[01]$'), // echo
  RegExp(r'^ATL[01]$'), // linefeeds
  RegExp(r'^ATS[01]$'), // spaces
  RegExp(r'^ATH[01]$'), // headers
  RegExp(r'^ATAT[012]$'), // adaptive timing
  RegExp(r'^ATST[0-9A-F]{2}$'), // reply timeout
  RegExp(r'^ATSP[0-9A-C]$'), // set protocol (auto or fixed)
  RegExp(r'^ATSPA[0-9A-C]$'),
  RegExp(r'^ATTP[0-9A-C]$'), // try protocol
  RegExp(r'^ATDPN?$'), // describe protocol
  RegExp(r'^ATRV$'), // battery voltage
  RegExp(r'^ATAL$'), // allow long messages
  RegExp(r'^ATCAF[01]$'), // CAN auto formatting
  // Address one module (11-bit CAN) for a manufacturer-specific read. Lasts
  // until the next ATSH or reset; nothing is stored in the adapter.
  RegExp(r'^ATSH[0-9A-F]{3}$'),
  // The same on 29-bit CAN: the five priority bits, then the other three
  // bytes of the identifier.
  RegExp(r'^ATCP[01][0-9A-F]$'),
  RegExp(r'^ATSH[0-9A-F]{6}$'),
];

/// Normalizes [command] (uppercase, no spaces) and returns it if it may be
/// sent; throws [CommandPolicyError] if not.
String checkCommand(String command) {
  final c = command.replaceAll(RegExp(r'\s'), '').toUpperCase();
  if (c.isEmpty) throw CommandPolicyError(command, 'is empty');
  if (c.startsWith('AT')) {
    if (_allowedAt.any((r) => r.hasMatch(c))) return c;
    throw CommandPolicyError(command, 'is not an allowed AT command');
  }
  if (!isHex(c) || c.length.isOdd) {
    throw CommandPolicyError(command, 'is not hex bytes or an AT command');
  }
  final service = int.parse(c.substring(0, 2), radix: 16);
  if (!readOnlyServices.contains(service)) {
    throw CommandPolicyError(
        command, 'uses service ${hexByte(service)}, which is not read-only');
  }
  if (service == 0x22 && c.length != 6) {
    throw CommandPolicyError(
        command, 'must read exactly one two-byte identifier');
  }
  if (c.length > 14) {
    throw CommandPolicyError(command, 'is longer than one CAN frame');
  }
  return c;
}
