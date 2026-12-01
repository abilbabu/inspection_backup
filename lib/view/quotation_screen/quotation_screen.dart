import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:inspection/apiServices/api_services.dart';
import 'package:inspection/controller/homeScreen_controller.dart';
import 'package:inspection/utils/app_theme/app_theme.dart';
import 'package:inspection/utils/constant/appTextStyle_constants.dart';
import 'package:inspection/utils/constant/color_constants.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shimmer_animation/shimmer_animation.dart';

/// Quotation tab: every job card that reached the quotation stage.
/// Tapping a card opens the technician summary for that job.
class QuotationListPage extends StatefulWidget {
  const QuotationListPage({super.key});

  /// 9 = Quotation Requested, 19 = Quotation Verification In Progress.
  static const List<int> quotationStatuses = [9, 19];

  @override
  State<QuotationListPage> createState() => _QuotationListPageState();
}

class _QuotationListPageState extends State<QuotationListPage> {
  static const int _pageSize = 15;

  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  final HomescreenController _statusHelper = HomescreenController();
  Timer? _searchDebounce;

  List<Map<String, dynamic>> _allQuotations = []; // full list from API
  List<Map<String, dynamic>> _filtered = []; // after search + filter
  List<Map<String, dynamic>> _visible = []; // current page slice
  bool _isLoading = true;
  bool _isMoreLoading = false;
  bool _hasMore = false;
  bool _hasError = false;
  int _loadedPages = 0;
  String _searchText = '';
  int? _statusFilter; // null = all

  @override
  void initState() {
    super.initState();
    _fetchQuotations();

    _scrollController.addListener(() {
      if (_scrollController.position.pixels >=
          _scrollController.position.maxScrollExtent - 200) {
        _loadNextPage();
      }
    });

    _searchController.addListener(() {
      _searchDebounce?.cancel();
      _searchDebounce = Timer(const Duration(milliseconds: 400), () {
        final text = _searchController.text.trim();
        if (!mounted || text == _searchText) return;
        setState(() => _searchText = text);
        _applyFilterAndReset();
      });
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    _searchDebounce?.cancel();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Data
  // ---------------------------------------------------------------------------

  Future<void> _fetchQuotations() async {
    if (!mounted) return;
    setState(() {
      _isLoading = _allQuotations.isEmpty;
      _hasError = false;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final userToken = prefs.getString('userToken');
      final userId = prefs.getString('userId');
      final userDepartment = prefs.getString('userDepartment');
      if (userId == null || userToken == null || userDepartment == null) return;

      final response = await http.post(
        Uri.parse(ApiServices.allInspectionList),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $userToken',
        },
        body: jsonEncode({
          'userId': int.parse(userId),
          'userDepartment': int.tryParse(userDepartment) ?? 0,
        }),
      );
      if (!mounted) return;

      if (response.statusCode != 200) {
        _hasError = _allQuotations.isEmpty;
        return;
      }

      final res = json.decode(response.body);
      final data = res['data'];
      final List rawList = data is Map && data['content'] is List
          ? data['content'] as List
          : (data is List ? data : const []);

      final List<Map<String, dynamic>> mapped = [];
      for (final raw in rawList) {
        if (raw is! Map) continue;
        final item = Map<String, dynamic>.from(raw);
        final status = int.tryParse(
              _statusHelper.normalizeStatus(item['jobStatus']?.toString()),
            ) ??
            -1;
        if (!QuotationListPage.quotationStatuses.contains(status)) continue;
        mapped.add(_mapItem(item, status));
      }

      // Newest first.
      mapped.sort((a, b) {
        final aId = int.tryParse(a['jobId'].toString()) ?? 0;
        final bId = int.tryParse(b['jobId'].toString()) ?? 0;
        return bId.compareTo(aId);
      });
      _allQuotations = mapped;
    } catch (_) {
      _hasError = _allQuotations.isEmpty;
    } finally {
      if (mounted) _applyFilterAndReset();
    }
  }

  Map<String, dynamic> _mapItem(Map<String, dynamic> raw, int status) {
    final vehicle = raw['vehicle'] is Map
        ? Map<String, dynamic>.from(raw['vehicle'])
        : <String, dynamic>{};
    final customer = raw['customer'] is Map
        ? Map<String, dynamic>.from(raw['customer'])
        : <String, dynamic>{};
    return {
      ...raw,
      'jobId': raw['jobId']?.toString() ?? '',
      'jobNo': raw['jobNo']?.toString() ?? '',
      'jobLaabsJobcardno': (raw['jobLaabsJobcardno'] ??
                  raw['laabsjobCardNo'] ??
                  raw['laabsJobCardNo'])
              ?.toString() ??
          '',
      'jobStatus': status.toString(),
      'plateNo': (vehicle['vRegNo'] ?? raw['jobRegNo'] ?? '').toString(),
      'vinNo': (vehicle['vVinNo'] ?? '').toString(),
      'make': (vehicle['vMake'] ?? '').toString(),
      'model': (vehicle['vModel'] ?? '').toString(),
      'year': (vehicle['vModelYear'] ?? '').toString(),
      'odometer': (vehicle['vOdometer'] ?? '').toString(),
      'customerName': (customer['custName'] ?? raw['custName'] ?? '').toString(),
      'jobCreatedOn': (raw['jobCreatedOn'] ?? raw['createdOn'] ?? '').toString(),
      'vehicle': vehicle,
      'isQuick': ColorConstants.isQuickInspection(raw),
    };
  }

  void _applyFilterAndReset() {
    if (!mounted) return;
    final query = _searchText.toLowerCase();
    _filtered = _allQuotations.where((item) {
      if (_statusFilter != null &&
          item['jobStatus'] != _statusFilter.toString()) {
        return false;
      }
      if (query.isEmpty) return true;
      return [
        item['jobNo'],
        item['plateNo'],
        item['vinNo'],
        item['jobLaabsJobcardno'],
        item['customerName'],
      ].any((v) => v.toString().toLowerCase().contains(query));
    }).toList();

    setState(() {
      _visible = _filtered.take(_pageSize).toList();
      _loadedPages = 1;
      _hasMore = _filtered.length > _visible.length;
      _isLoading = false;
      _isMoreLoading = false;
    });
  }

  void _loadNextPage() {
    if (!mounted || !_hasMore || _isMoreLoading || _isLoading) return;
    setState(() => _isMoreLoading = true);

    // Small delay so the footer loader is visible and scroll stays smooth.
    Future.delayed(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      final start = _loadedPages * _pageSize;
      final end = (start + _pageSize).clamp(0, _filtered.length);
      setState(() {
        if (start < _filtered.length) {
          _visible.addAll(_filtered.sublist(start, end));
          _loadedPages++;
        }
        _hasMore = end < _filtered.length;
        _isMoreLoading = false;
      });
    });
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go('/home');
      },
      child: Scaffold(
        body: AppTheme(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 50),
              _headerSection(),
              const SizedBox(height: 12),
              _searchSection(),
              const SizedBox(height: 8),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _fetchQuotations,
                  child: _isLoading
                      ? _shimmerLoading()
                      : _visible.isEmpty
                          ? _emptyStateView()
                          : _listView(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _headerSection() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Quotations',
                  style: ApptextstyleConstants.regularText(
                    fontSize: 20,
                    color: ColorConstants.whiteColor,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _isLoading
                      ? 'Loading…'
                      : '${_allQuotations.length} job card${_allQuotations.length == 1 ? '' : 's'} awaiting quotation',
                  style: ApptextstyleConstants.extraLightText(
                    fontSize: 12,
                    color: ColorConstants.whiteColor,
                  ),
                ),
              ],
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: IconButton(
              icon: const Icon(Icons.refresh, color: Colors.white, size: 20),
              onPressed: _fetchQuotations,
              tooltip: 'Refresh',
            ),
          ),
        ],
      ),
    );
  }

  Widget _searchSection() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: SizedBox(
        height: 44,
        child: TextField(
          controller: _searchController,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Search job card, plate, VIN or customer',
            hintStyle: const TextStyle(color: Colors.grey, fontSize: 13),
            prefixIcon: const Icon(Icons.search, color: Colors.grey),
            suffixIcon: _searchController.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, color: Colors.grey),
                    onPressed: () {
                      _searchController.clear();
                      FocusScope.of(context).unfocus();
                    },
                  )
                : null,
            filled: true,
            fillColor: Colors.white,
            contentPadding: const EdgeInsets.symmetric(vertical: 0),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(30),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ),
    );
  }

  Widget _listView() {
    return ListView.separated(
      controller: _scrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(top: 8, bottom: 120, left: 12, right: 12),
      itemCount: _visible.length + 1,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        if (index == _visible.length) return _listFooter();
        return _quotationCard(_visible[index]);
      },
    );
  }

  Widget _listFooter() {
    if (_isMoreLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
        ),
      );
    }
    if (_hasMore) {
      // Short list that doesn't fill the screen: let the user pull the next page.
      return Center(
        child: TextButton(
          onPressed: _loadNextPage,
          child: const Text('Load more'),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: Text(
          'Showing all ${_filtered.length} quotation${_filtered.length == 1 ? '' : 's'}',
          style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
        ),
      ),
    );
  }

  String _formatDate(String raw) {
    if (raw.isEmpty) return '';
    try {
      return DateFormat('dd MMM yyyy').format(DateTime.parse(raw).toLocal());
    } catch (_) {
      return '';
    }
  }

  Widget _quotationCard(Map<String, dynamic> item) {
    final status = int.tryParse(item['jobStatus'].toString()) ?? 9;
    final statusText = _statusHelper.getJobStatusText(status.toString());
    final Color accent =
        status == 19 ? const Color(0xFF6A4CE0) : const Color(0xFF0E9F6E);
    final String laabs = item['jobLaabsJobcardno'].toString();
    final bool showLaabs =
        laabs.trim().isNotEmpty && laabs.trim().toLowerCase() != 'null';
    final String vehicleName =
        '${item['make']} ${item['model']}'.trim();
    final String date = _formatDate(item['jobCreatedOn'].toString());
    final String customer = item['customerName'].toString();
    final bool showCustomer =
        customer.trim().isNotEmpty && customer.trim().toLowerCase() != 'null';
    final bool isQuick = item['isQuick'] == true;
    final Color typeColor =
        ColorConstants.getInspectionTypeIndicatorColor(isQuick);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          final int jobId = int.tryParse(item['jobId'].toString()) ?? 0;
          if (jobId == 0) return;
          context.go('/jobcarddetails', extra: jobId);
        },
        child: Ink(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: accent.withOpacity(0.18)),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF0066A6).withOpacity(0.07),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Row 1: logo, job no + vehicle, status
                Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(color: accent.withOpacity(0.25)),
                      ),
                      child: Image.asset(
                        'assets/image/benz.png',
                        fit: BoxFit.contain,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item['jobNo'].toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ApptextstyleConstants.mediumText(
                              fontSize: 13.5,
                              color: ColorConstants.blackColor,
                            ),
                          ),
                          if (vehicleName.isNotEmpty)
                            Text(
                              [vehicleName, item['year']]
                                  .where((e) => e.toString().isNotEmpty)
                                  .join(' • '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey.shade700,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    _pill(statusText, accent),
                  ],
                ),
                const SizedBox(height: 6),
                // Row 2: plate, VIN, laabs / customer
                Row(
                  children: [
                    Expanded(
                      flex: 4,
                      child: _infoTile(
                        Icons.confirmation_number_outlined,
                        'Plate',
                        item['plateNo'].toString(),
                      ),
                    ),
                    Expanded(
                      flex: 6,
                      child: _infoTile(
                        Icons.qr_code_2_rounded,
                        'VIN',
                        item['vinNo'].toString(),
                      ),
                    ),
                  ],
                ),
                if (showLaabs || showCustomer) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        flex: 4,
                        child: showLaabs
                            ? _infoTile(
                                Icons.receipt_long_outlined,
                                'Laabs',
                                laabs,
                              )
                            : const SizedBox(),
                      ),
                      Expanded(
                        flex: 6,
                        child: showCustomer
                            ? _infoTile(
                                Icons.person_outline_rounded,
                                'Customer',
                                customer,
                              )
                            : const SizedBox(),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 6),
                // Row 3: type, date, action
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: typeColor.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        isQuick ? 'QUICK' : 'GENERAL',
                        style: TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.5,
                          color: typeColor,
                        ),
                      ),
                    ),
                    if (date.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Icon(Icons.calendar_today_outlined,
                          size: 11, color: Colors.grey.shade500),
                      const SizedBox(width: 3),
                      Text(
                        date,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    ],
                    const Spacer(),
                    const Text(
                      'View Details',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: ColorConstants.lightblueColor,
                      ),
                    ),
                    const SizedBox(width: 2),
                    const Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 11,
                      color: ColorConstants.lightblueColor,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pill(String text, Color color) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 120),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  /// Single-line "label value" pair: small icon, grey label, bold value.
  Widget _infoTile(IconData icon, String label, String value) {
    final v = value.trim();
    return Row(
      children: [
        Icon(icon, size: 12, color: Colors.grey.shade500),
        const SizedBox(width: 4),
        Text(
          '$label ',
          style: TextStyle(fontSize: 10, color: Colors.grey.shade500),
        ),
        Expanded(
          child: Text(
            (v.isEmpty || v.toLowerCase() == 'null') ? '—' : v,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: Color(0xFF1F2933),
            ),
          ),
        ),
      ],
    );
  }

  Widget _emptyStateView() {
    final bool filtered = _searchText.isNotEmpty || _statusFilter != null;
    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      child: Container(
        height: 420,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: ColorConstants.lightblueColor.withOpacity(0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                _hasError ? Icons.cloud_off_rounded : Icons.request_quote_outlined,
                size: 48,
                color: ColorConstants.lightblueColor,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              _hasError ? 'Couldn\'t load quotations' : 'No Quotations Found',
              style: ApptextstyleConstants.mediumText(
                fontSize: 16,
                color: Colors.black87,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _hasError
                  ? 'Pull down or tap refresh to try again.'
                  : filtered
                      ? 'Nothing matches your search or filter.'
                      : 'There are no quotations available at the moment.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.grey, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  Widget _shimmerLoading() {
    return Shimmer(
      duration: const Duration(seconds: 2),
      color: Colors.white,
      colorOpacity: 0.3,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 8, bottom: 120, left: 12, right: 12),
        itemCount: 4,
        separatorBuilder: (_, __) => const SizedBox(height: 12),
        itemBuilder: (context, index) => Container(
          height: 150,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: Colors.grey.shade200,
          ),
        ),
      ),
    );
  }
}
