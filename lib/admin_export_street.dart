import 'package:flutter/material.dart';
import 'admin_report_query.dart';

List<AdminReportRow> reportsOnStreet(
  List<AdminReportRow> rows,
  String? street,
) => street == null
    ? rows
    : rows.where((r) => r.streetName.toLowerCase() == street).toList();

String exportSummary(int count, int unavailable) =>
    'Exported $count report(s).${unavailable == 0 ? '' : ' $unavailable photo(s) could not be loaded.'}';

class AdminExportStreet extends StatelessWidget {
  const AdminExportStreet({
    super.key,
    required this.rows,
    required this.selected,
    required this.onChanged,
  });
  final List<AdminReportRow> rows;
  final String? selected;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final streets = {
      for (final r in rows) r.streetName.toLowerCase(): r.streetName,
    };
    if (selected != null) streets.putIfAbsent(selected!, () => selected!);
    return InputDecorator(
      decoration: const InputDecoration(labelText: 'Street'),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isExpanded: true,
          isDense: true,
          value: selected,
          hint: const Text('All streets'),
          items: [
            const DropdownMenuItem(value: null, child: Text('All streets')),
            for (final key in streets.keys.toList()..sort())
              DropdownMenuItem(
                value: key,
                child: Text(
                  key.isEmpty ? 'Street not recorded' : streets[key]!,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }
}
