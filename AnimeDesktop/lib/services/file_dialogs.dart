import 'dart:io';

/// Opens the native Windows "open file" dialog without adding a plugin (the
/// desktop build avoids plugin symlink requirements).
///
/// Returns the absolute path, or null when the dialog was cancelled.
Future<String?> pickFile({
  String title = 'Choose a file',
  String filter = 'Supported files|*.xml;*.csv|All files|*.*',
}) async {
  final script =
      '''
Add-Type -AssemblyName System.Windows.Forms;
\$dialog = New-Object System.Windows.Forms.OpenFileDialog;
\$dialog.Title = '$title';
\$dialog.Filter = '$filter';
\$dialog.Multiselect = \$false;
\$dialog.RestoreDirectory = \$true;
if (\$dialog.ShowDialog() -eq 'OK') { Write-Output \$dialog.FileName }
''';
  try {
    final result = await Process.run('powershell', [
      '-NoProfile',
      '-STA',
      '-Command',
      script,
    ]);
    if (result.exitCode != 0) return null;
    final path = (result.stdout as String).trim();
    return path.isEmpty ? null : path;
  } on Object {
    return null;
  }
}
