import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../examples/example_case.dart';
import '../examples/example_catalog.dart';
import '../transport/hardware_printer_transport.dart';
import 'example_detail_page.dart';
import 'hardware_validation_page.dart';
import 'raw_print_lab_page.dart';
import 'printable_widget_page.dart';
import 'calibration_page.dart';

/// Main Gallery Home Page displaying all Portakal use cases organized by category.
class ExampleGalleryPage extends StatefulWidget {
  final HardwarePrinterTransport? transport;

  const ExampleGalleryPage({super.key, this.transport});

  @override
  State<ExampleGalleryPage> createState() => _ExampleGalleryPageState();
}

class _ExampleGalleryPageState extends State<ExampleGalleryPage> {
  ExampleCategory? _selectedCategory;
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  HardwarePrinterTransport? _ownedTransport;

  HardwarePrinterTransport _hardwareTransport() =>
      widget.transport ??
      (_ownedTransport ??= FlutterThermalPrinterTransport());

  @override
  void dispose() {
    _searchController.dispose();
    _ownedTransport?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filteredCases = ExampleCatalog.filterCases(
      category: _selectedCategory,
      searchQuery: _searchQuery,
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Portakal Print Lab'),
        backgroundColor: Colors.deepOrange.shade700,
        foregroundColor: Colors.white,
      ),
      body: Column(
        children: [
          // Search & Filter Bar
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            color: Colors.grey.shade50,
            child: Column(
              children: [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Choose a template or open the Virtual Print Lab. Physical printing is separate.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      key: const Key('open_virtual_lab_button'),
                      icon: const Icon(Icons.biotech_outlined),
                      label: const Text('Virtual Lab'),
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const RawPrintLabPage(),
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('open_printable_widget_button'),
                      icon: const Icon(Icons.widgets_outlined),
                      label: const Text('Widget Preview'),
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const PrintableWidgetPage(),
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('open_calibration_button'),
                      icon: const Icon(Icons.straighten),
                      label: const Text('Calibration'),
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => CalibrationPage(
                            transportFactory: kIsWeb && widget.transport == null
                                ? null : _hardwareTransport,
                          ),
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('open_hardware_bench_button'),
                      icon: const Icon(Icons.science_outlined),
                      label: const Text('Physical Bench'),
                      onPressed: kIsWeb && widget.transport == null
                          ? null
                          : () {
                              try {
                                final transport = _hardwareTransport();
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => HardwareValidationPage(
                                      transport: transport,
                                    ),
                                  ),
                                );
                              } catch (error) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Physical transport unavailable: $error',
                                    ),
                                  ),
                                );
                              }
                            },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('gallery_search_field'),
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText:
                        'Search ${ExampleCatalog.allCases.length} practical use cases...',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              setState(() {
                                _searchController.clear();
                                _searchQuery = '';
                              });
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(
                      vertical: 0,
                      horizontal: 16,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: Colors.grey.shade300),
                    ),
                  ),
                  onChanged: (val) {
                    setState(() {
                      _searchQuery = val;
                    });
                  },
                ),
                const SizedBox(height: 8),
                // Category Filter Chips
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      FilterChip(
                        key: const Key('category_all'),
                        selected: _selectedCategory == null,
                        label: Text('All (${ExampleCatalog.allCases.length})'),
                        onSelected: (_) {
                          setState(() {
                            _selectedCategory = null;
                          });
                        },
                      ),
                      const SizedBox(width: 6),
                      ...ExampleCategory.values.map((cat) {
                        final count = ExampleCatalog.getByCategory(cat).length;
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: FilterChip(
                            key: Key('category_${cat.name}'),
                            selected: _selectedCategory == cat,
                            label: Text('${cat.label} ($count)'),
                            onSelected: (selected) {
                              setState(() {
                                _selectedCategory = selected ? cat : null;
                              });
                            },
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),

          // Use Case List
          Expanded(
            child: filteredCases.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.search_off,
                          size: 48,
                          color: Colors.grey.shade400,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'No examples match your filter.',
                          style: TextStyle(
                            color: Colors.grey.shade600,
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: filteredCases.length,
                    itemBuilder: (context, index) {
                      final item = filteredCases[index];
                      return Card(
                        key: Key('example_card_${item.id}'),
                        margin: const EdgeInsets.only(bottom: 12),
                        elevation: 1,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: Colors.grey.shade200),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ExampleDetailPage(
                                  exampleCase: item,
                                  transport: widget.transport,
                                  transportFactory: _hardwareTransport,
                                ),
                              ),
                            );
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        item.title,
                                        style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    const Icon(
                                      Icons.arrow_forward_ios,
                                      size: 14,
                                      color: Colors.grey,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  item.description,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: Colors.grey.shade700,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Chip(
                                      label: Text(
                                        item.category.label,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      backgroundColor:
                                          Colors.deepOrange.shade50,
                                      side: BorderSide(
                                        color: Colors.deepOrange.shade200,
                                      ),
                                    ),
                                    Chip(
                                      avatar: const Icon(
                                        Icons.aspect_ratio,
                                        size: 12,
                                      ),
                                      label: Text(
                                        item.recommendedMedia,
                                        style: const TextStyle(fontSize: 11),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      backgroundColor: Colors.grey.shade100,
                                    ),
                                    Text(
                                      '${item.testedProtocols.length} protocols compiled',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Colors.green.shade800,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
