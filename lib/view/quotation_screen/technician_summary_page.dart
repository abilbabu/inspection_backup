import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:inspection/controller/homeScreen_controller.dart';
import 'package:inspection/controller/inspectionSummaryPage_controller.dart';
import 'package:inspection/utils/constant/appTextStyle_constants.dart';
import 'package:inspection/utils/constant/color_constants.dart';
import 'package:inspection/view/global_widgets/fullScreenImage.dart';
import 'package:inspection/view/inspection_screen/inspection_summary_page.dart'
    show InspectionItem, InspectionStatus;
import 'package:inspection/view/inspection_screen/widgets/inspection_fullscreenvideo.dart';
import 'package:provider/provider.dart';
import 'package:shimmer_animation/shimmer_animation.dart';

/// Read-only technician summary opened from the Quotation tab.
///
/// Uses the same data and inspection / re-inspection rules as
/// [InspectionSummaryPage], presented as a review screen.
class TechnicianSummaryPage extends StatefulWidget {
  final int jobId;

  /// The quotation list row, used for the header until the summary loads.
  final Map<String, dynamic>? listItem;

  const TechnicianSummaryPage({super.key, required this.jobId, this.listItem});

  @override
  State<TechnicianSummaryPage> createState() => _TechnicianSummaryPageState();
}

class _TechnicianSummaryPageState extends State<TechnicianSummaryPage> {
  static const _primary = Color(0xFF0066A6);
  static const _teal = Color(0xFF00BFA6);
  static const _ink = Color(0xFF1F2933);
  static const _surface = Color(0xFFF4F7FB);

  final AudioPlayer _audioPlayer = AudioPlayer();
  StreamSubscription<void>? _audioDoneSub;
  String? _playingUrl;
  bool _isPlaying = false;

  bool _loading = true;
  bool _error = false;
  Map<String, dynamic> _jobCard = {};

  /// false = inspection, true = re-inspection.
  bool _reMode = false;
  InspectionStatus? _statusFilter;
  final Set<String> _collapsed = {};

  @override
  void initState() {
    super.initState();
    _audioDoneSub = _audioPlayer.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _isPlaying = false);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _audioDoneSub?.cancel();
    _audioPlayer.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final res = await context
          .read<InspectionsummarypageController>()
          .getInspectionSummary(widget.jobId);
      if (!mounted) return;
      final data = res.data;
      final jc = data is Map ? (data['jobCard'] ?? data['jobcard']) : null;
      final controller = context.read<InspectionsummarypageController>();
      setState(() {
        _jobCard = jc is Map ? Map<String, dynamic>.from(jc) : {};
        _error = res.success != true;
        // Re-inspection finished? open on it by default.
        _reMode = controller.hasReinspection &&
            _hasMarked(controller, reMode: true) &&
            [12, 15, 16, 17, 19].contains(controller.jobStatus);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = true;
        _loading = false;
      });
    }
  }

  /// Back to the job card it was opened from; to the Quotations list otherwise.
  void _goBack() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/quotation');
    }
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  bool _hasMarked(InspectionsummarypageController c, {required bool reMode}) =>
      c.groupedItems.values.expand((e) => e).any(
            (i) => reMode ? i.isReInspectionMarked : i.isMarked,
          );

  InspectionStatus _statusOf(InspectionItem i) =>
      _reMode ? i.status : (i.originalStatus ?? i.status);

  List<String> _imagesOf(InspectionItem i) =>
      _reMode ? i.reInspectionImageUrls : i.imageUrls;
  String? _videoOf(InspectionItem i) =>
      _reMode ? i.reInspectionVideoUrl : i.videoUrl;
  String? _audioOf(InspectionItem i) =>
      _reMode ? i.reInspectionAudioUrl : i.audioUrl;
  String _noteOf(InspectionItem i) =>
      (_reMode ? i.reInspectionNote : i.note)?.trim() ?? '';
  String _descOf(InspectionItem i) =>
      (_reMode ? i.reInspectionInitialNote : i.initialNote)?.trim() ?? '';

  static int _severity(InspectionStatus s) {
    switch (s) {
      case InspectionStatus.replace:
        return 0;
      case InspectionStatus.repair:
        return 1;
      case InspectionStatus.poor:
        return 2;
      case InspectionStatus.good:
        return 3;
      case InspectionStatus.na:
        return 4;
    }
  }

  static Color _statusColor(InspectionStatus s) {
    switch (s) {
      case InspectionStatus.good:
        return ColorConstants.greenColor;
      case InspectionStatus.repair:
        return ColorConstants.orangecolor;
      case InspectionStatus.poor:
        return ColorConstants.textBlueColor;
      case InspectionStatus.replace:
        return const Color(0xFFE53935);
      case InspectionStatus.na:
        return Colors.blueGrey;
    }
  }

  static String _statusLabel(InspectionStatus s) {
    switch (s) {
      case InspectionStatus.good:
        return 'Good';
      case InspectionStatus.repair:
        return 'Repair';
      case InspectionStatus.poor:
        return 'Poor';
      case InspectionStatus.replace:
        return 'Replace';
      case InspectionStatus.na:
        return 'N/A';
    }
  }

  static IconData _statusIcon(InspectionStatus s) {
    switch (s) {
      case InspectionStatus.good:
        return Icons.check_circle_rounded;
      case InspectionStatus.repair:
        return Icons.build_circle_rounded;
      case InspectionStatus.poor:
        return Icons.trending_down_rounded;
      case InspectionStatus.replace:
        return Icons.swap_horizontal_circle_rounded;
      case InspectionStatus.na:
        return Icons.remove_circle_outline_rounded;
    }
  }

  String _str(dynamic v) {
    final s = v?.toString().trim() ?? '';
    return s.toLowerCase() == 'null' ? '' : s;
  }

  /// First non-empty value: summary job card, then list row.
  String _pick(List<dynamic> fromJobCard, List<dynamic> fromItem) {
    for (final v in [...fromJobCard, ...fromItem]) {
      final s = _str(v);
      if (s.isNotEmpty) return s;
    }
    return '';
  }

  Future<void> _toggleAudio(String url) async {
    if (_playingUrl == url && _isPlaying) {
      await _audioPlayer.pause();
      if (mounted) setState(() => _isPlaying = false);
      return;
    }
    if (_playingUrl == url) {
      await _audioPlayer.resume();
    } else {
      await _audioPlayer.stop();
      await _audioPlayer.play(UrlSource(url));
    }
    if (mounted) {
      setState(() {
        _playingUrl = url;
        _isPlaying = true;
      });
    }
  }

  void _openImage(String url, String label) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FullScreenImage(imageUrl: url, label: label),
      ),
    );
  }

  void _openVideo(String url, String label) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => InspectionFullScreenVideo(
          videoUrl: url,
          label: label,
          isReadOnly: true,
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<InspectionsummarypageController>();

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _goBack();
        },
        child: Scaffold(
          backgroundColor: _surface,
          body: RefreshIndicator(
            onRefresh: _load,
            edgeOffset: 120,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(child: _header(controller)),
                if (_loading)
                  SliverToBoxAdapter(child: _shimmer())
                else if (_error && controller.groupedItems.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _errorState(),
                  )
                else
                  ..._content(controller),
                const SliverToBoxAdapter(child: SizedBox(height: 32)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Header
  // ---------------------------------------------------------------------------

  Widget _header(InspectionsummarypageController controller) {
    final item = widget.listItem ?? const {};
    final vehicle = _jobCard['vehicle'] is Map
        ? Map<String, dynamic>.from(_jobCard['vehicle'])
        : <String, dynamic>{};
    final itemVehicle = item['vehicle'] is Map
        ? Map<String, dynamic>.from(item['vehicle'])
        : <String, dynamic>{};

    final jobNo = _pick([_jobCard['jobNo']], [item['jobNo']]);
    final make = _pick([vehicle['vMake']], [itemVehicle['vMake'], item['make']]);
    final model =
        _pick([vehicle['vModel']], [itemVehicle['vModel'], item['model']]);
    final year = _pick(
        [vehicle['vModelYear']], [itemVehicle['vModelYear'], item['year']]);
    final plate = _pick([vehicle['vRegNo'], _jobCard['jobRegNo']],
        [item['plateNo'], itemVehicle['vRegNo']]);
    final vin =
        _pick([vehicle['vVinNo']], [item['vinNo'], itemVehicle['vVinNo']]);
    final odo = _pick(
        [vehicle['vOdometer']], [itemVehicle['vOdometer'], item['odometer']]);
    final laabs = _pick([
      _jobCard['jobLaabsJobcardno'],
      _jobCard['laabsjobCardNo'],
      _jobCard['laabsJobCardNo'],
    ], [
      item['jobLaabsJobcardno']
    ]);
    final statusRaw = controller.jobStatus != 0 && !_loading
        ? controller.jobStatus.toString()
        : _str(item['jobStatus']);
    final statusText = statusRaw.isEmpty
        ? ''
        : HomescreenController().getJobStatusText(statusRaw);
    final vehicleName = [make, model].where((e) => e.isNotEmpty).join(' ');

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [_primary, _teal],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: _goBack,
                    icon: const Icon(Icons.arrow_back_ios_new_rounded,
                        color: Colors.white, size: 20),
                  ),
                  const Expanded(
                    child: Text(
                      'Technician Summary',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (statusText.isNotEmpty)
                    Container(
                      constraints: const BoxConstraints(maxWidth: 150),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.18),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.white.withOpacity(0.4)),
                      ),
                      child: Text(
                        statusText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Row(
                  children: [
                    Container(
                      width: 60,
                      height: 60,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.12),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Image.asset('assets/image/benz.png',
                          fit: BoxFit.contain),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            jobNo.isEmpty ? 'Job #${widget.jobId}' : jobNo,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.3,
                            ),
                          ),
                          if (vehicleName.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              [vehicleName, year]
                                  .where((e) => e.isNotEmpty)
                                  .join(' • '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withOpacity(0.9),
                                fontSize: 13,
                              ),
                            ),
                          ],
                          if (!_loading && controller.inspectionFormName.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              controller.inspectionFormName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withOpacity(0.75),
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (plate.isNotEmpty)
                      _headerChip(Icons.confirmation_number_outlined, plate),
                    if (vin.isNotEmpty) _headerChip(Icons.qr_code_2_rounded, vin),
                    if (odo.isNotEmpty)
                      _headerChip(Icons.speed_rounded, '$odo km'),
                    if (laabs.isNotEmpty)
                      _headerChip(Icons.receipt_long_outlined, 'Laabs $laabs'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _headerChip(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.15),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: Colors.white),
          const SizedBox(width: 5),
          Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Content
  // ---------------------------------------------------------------------------

  List<Widget> _content(InspectionsummarypageController controller) {
    final showToggle = controller.hasReinspection &&
        _hasMarked(controller, reMode: true);
    if (!showToggle && _reMode) _reMode = false;

    // Marked items for the current mode, grouped by category.
    final Map<String, List<InspectionItem>> groups = {};
    final Map<InspectionStatus, int> counts = {
      for (final s in InspectionStatus.values) s: 0,
    };
    controller.groupedItems.forEach((category, items) {
      final marked = items
          .where((i) => _reMode ? i.isReInspectionMarked : i.isMarked)
          .toList();
      for (final i in marked) {
        counts[_statusOf(i)] = counts[_statusOf(i)]! + 1;
      }
      final visible = marked
          .where((i) => _statusFilter == null || _statusOf(i) == _statusFilter)
          .toList()
        ..sort((a, b) => _severity(_statusOf(a)).compareTo(_severity(_statusOf(b))));
      if (visible.isNotEmpty) groups[category] = visible;
    });
    final total = counts.values.fold<int>(0, (a, b) => a + b);

    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (showToggle) ...[
                _modeToggle(),
                const SizedBox(height: 14),
              ],
              _overviewCard(counts, total),
              const SizedBox(height: 14),
              _commentsCard(controller),
              const SizedBox(height: 18),
              Row(
                children: [
                  Text(
                    'Component Findings',
                    style: ApptextstyleConstants.mediumText(
                      fontSize: 16,
                      color: _ink,
                    ),
                  ),
                  const Spacer(),
                  if (_statusFilter != null)
                    GestureDetector(
                      onTap: () => setState(() => _statusFilter = null),
                      child: Row(
                        children: [
                          Text(
                            'Clear filter',
                            style: TextStyle(
                              fontSize: 12,
                              color: _primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 2),
                          const Icon(Icons.close_rounded,
                              size: 14, color: _primary),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
            ],
          ),
        ),
      ),
      if (groups.isEmpty)
        SliverToBoxAdapter(child: _emptyFindings())
      else
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final entry = groups.entries.elementAt(index);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _categoryCard(entry.key, entry.value),
                );
              },
              childCount: groups.length,
            ),
          ),
        ),
    ];
  }

  Widget _modeToggle() {
    Widget seg(String label, bool value, IconData icon) {
      final selected = _reMode == value;
      return Expanded(
        child: GestureDetector(
          onTap: () {
            if (selected) return;
            setState(() {
              _reMode = value;
              _statusFilter = null;
            });
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              gradient: selected
                  ? const LinearGradient(colors: [_primary, _teal])
                  : null,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon,
                    size: 16, color: selected ? Colors.white : Colors.grey),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white : Colors.grey.shade600,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: _softShadow,
      ),
      child: Row(
        children: [
          seg('Inspection', false, Icons.fact_check_outlined),
          seg('Re-Inspection', true, Icons.replay_circle_filled_outlined),
        ],
      ),
    );
  }

  List<BoxShadow> get _softShadow => [
        BoxShadow(
          color: _primary.withOpacity(0.07),
          blurRadius: 16,
          offset: const Offset(0, 6),
        ),
      ];

  Widget _overviewCard(Map<InspectionStatus, int> counts, int total) {
    final order = [
      InspectionStatus.replace,
      InspectionStatus.repair,
      InspectionStatus.poor,
      InspectionStatus.good,
      InspectionStatus.na,
    ];
    final attention = (counts[InspectionStatus.replace] ?? 0) +
        (counts[InspectionStatus.repair] ?? 0) +
        (counts[InspectionStatus.poor] ?? 0);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: _softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                _reMode ? 'Re-Inspection Overview' : 'Inspection Overview',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: _ink,
                ),
              ),
              const Spacer(),
              Text(
                '$total checked',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            attention == 0
                ? 'No components need attention'
                : '$attention component${attention == 1 ? '' : 's'} need attention',
            style: TextStyle(
              fontSize: 12,
              color: attention == 0
                  ? ColorConstants.greenColor
                  : const Color(0xFFE53935),
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 12),
          // Proportion bar
          if (total > 0)
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                height: 8,
                child: Row(
                  children: [
                    for (final s in order)
                      if ((counts[s] ?? 0) > 0)
                        Expanded(
                          flex: counts[s]!,
                          child: Container(color: _statusColor(s)),
                        ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 14),
          Row(
            children: [
              for (int i = 0; i < order.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(child: _statTile(order[i], counts[order[i]] ?? 0)),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _statTile(InspectionStatus s, int count) {
    final color = _statusColor(s);
    final selected = _statusFilter == s;
    return GestureDetector(
      onTap: count == 0
          ? null
          : () => setState(() => _statusFilter = selected ? null : s),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? color : color.withOpacity(count == 0 ? 0.04 : 0.09),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? color : color.withOpacity(0.18),
          ),
        ),
        child: Column(
          children: [
            Text(
              '$count',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: selected
                    ? Colors.white
                    : (count == 0 ? color.withOpacity(0.4) : color),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              _statusLabel(s),
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.white : Colors.grey.shade700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _commentsCard(InspectionsummarypageController c) {
    // Same comment selection as InspectionSummaryPage.
    final String tech = _reMode
        ? (c.hasReinspection ? c.technicianComment.trim() : '')
        : (c.previousTechnicianComment.trim().isNotEmpty
            ? c.previousTechnicianComment.trim()
            : c.technicianComment.trim());
    final List<String> images = _reMode
        ? c.technicianImages
        : (c.previousTechnicianImages.isNotEmpty
            ? c.previousTechnicianImages
            : c.technicianImages);
    final List<String> videos = _reMode
        ? c.technicianVideos
        : (c.previousTechnicianVideos.isNotEmpty
            ? c.previousTechnicianVideos
            : c.technicianVideos);
    final String sa = c.previousSaComment.trim().isNotEmpty
        ? c.previousSaComment.trim()
        : c.saComment.trim();
    final String sup = c.previousSupervisorComment.trim().isNotEmpty
        ? c.previousSupervisorComment.trim()
        : c.supervisorComment.trim();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: _softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: _primary.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.engineering_rounded,
                    size: 18, color: _primary),
              ),
              const SizedBox(width: 10),
              const Text(
                'Technician Remarks',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: _ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _quote(tech.isEmpty ? 'No comments added.' : tech, muted: tech.isEmpty),
          if (images.isNotEmpty || videos.isNotEmpty) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 72,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final url in images)
                    _thumb(url, onTap: () => _openImage(url, 'Technician Photo')),
                  for (final url in videos)
                    _videoThumb(onTap: () => _openVideo(url, 'Technician Video')),
                ],
              ),
            ),
          ],
          if (sa.isNotEmpty || sup.isNotEmpty) ...[
            const SizedBox(height: 14),
            Divider(height: 1, color: Colors.grey.shade200),
            const SizedBox(height: 12),
            if (sa.isNotEmpty) _labeledRemark('Service Advisor', sa),
            if (sa.isNotEmpty && sup.isNotEmpty) const SizedBox(height: 10),
            if (sup.isNotEmpty) _labeledRemark('Supervisor', sup),
          ],
        ],
      ),
    );
  }

  Widget _quote(String text, {bool muted = false}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(12),
        border: Border(left: BorderSide(color: _teal, width: 3)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          height: 1.4,
          color: muted ? Colors.grey : _ink,
          fontStyle: muted ? FontStyle.italic : FontStyle.normal,
        ),
      ),
    );
  }

  Widget _labeledRemark(String label, String text) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: TextStyle(
            fontSize: 10,
            letterSpacing: 0.8,
            fontWeight: FontWeight.w700,
            color: Colors.grey.shade600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          text,
          style: const TextStyle(fontSize: 12.5, height: 1.4, color: _ink),
        ),
      ],
    );
  }

  Widget _categoryCard(String category, List<InspectionItem> items) {
    final collapsed = _collapsed.contains(category);
    final worst = items.map(_statusOf).reduce(
          (a, b) => _severity(a) <= _severity(b) ? a : b,
        );

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: _softShadow,
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => setState(() {
              collapsed ? _collapsed.remove(category) : _collapsed.add(category);
            }),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Row(
                children: [
                  Container(
                    width: 4,
                    height: 22,
                    decoration: BoxDecoration(
                      color: _statusColor(worst),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      category,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(
                      color: _surface,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '${items.length}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: collapsed ? -0.25 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(Icons.keyboard_arrow_down_rounded,
                        color: Colors.grey.shade600),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 220),
            crossFadeState:
                collapsed ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            firstChild: Column(
              children: [
                for (int i = 0; i < items.length; i++) ...[
                  Divider(height: 1, color: Colors.grey.shade100),
                  _findingTile(items[i]),
                ],
              ],
            ),
            secondChild: const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  Widget _findingTile(InspectionItem item) {
    final status = _statusOf(item);
    final color = _statusColor(status);
    final images = _imagesOf(item);
    final video = _videoOf(item);
    final audio = _audioOf(item);
    final note = _noteOf(item);
    final desc = _descOf(item);
    final hasMedia = images.isNotEmpty || video != null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(_statusIcon(status), size: 20, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  item.title,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: _ink,
                    height: 1.3,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: color.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  _statusLabel(status).toUpperCase(),
                  style: TextStyle(
                    fontSize: 10,
                    letterSpacing: 0.5,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
          if (_reMode &&
              item.originalStatus != null &&
              item.originalStatus != item.status) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(left: 30),
              child: Row(
                children: [
                  Text(
                    'Was ',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                  ),
                  Text(
                    _statusLabel(item.originalStatus!),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: _statusColor(item.originalStatus!),
                    ),
                  ),
                  Icon(Icons.arrow_right_alt_rounded,
                      size: 16, color: Colors.grey.shade500),
                  Text(
                    _statusLabel(item.status),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (desc.isNotEmpty || note.isNotEmpty) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(left: 30),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (note.isNotEmpty)
                    _noteBox(Icons.sticky_note_2_outlined, note),
                  if (note.isNotEmpty && desc.isNotEmpty)
                    const SizedBox(height: 6),
                  if (desc.isNotEmpty)
                    _noteBox(Icons.notes_rounded, desc),
                ],
              ),
            ),
          ],
          if (hasMedia) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(left: 30),
              child: SizedBox(
                height: 64,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final url in images)
                      _thumb(url,
                          size: 64, onTap: () => _openImage(url, item.title)),
                    if (video != null)
                      _videoThumb(
                          size: 64, onTap: () => _openVideo(video, item.title)),
                  ],
                ),
              ),
            ),
          ],
          if (audio != null) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(left: 30),
              child: _audioChip(audio),
            ),
          ],
        ],
      ),
    );
  }

  Widget _noteBox(IconData icon, String text) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 14, color: Colors.grey.shade500),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 12, height: 1.4, color: _ink),
            ),
          ),
        ],
      ),
    );
  }

  Widget _thumb(String url, {double size = 72, required VoidCallback onTap}) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: size,
            height: size,
            color: _surface,
            child: Image.network(
              url,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Icon(Icons.broken_image_outlined,
                  color: Colors.grey.shade400),
              loadingBuilder: (_, child, progress) {
                if (progress == null) return child;
                return const Center(
                  child: SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _videoThumb({double size = 72, required VoidCallback onTap}) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF243B55), Color(0xFF141E30)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 28),
              SizedBox(height: 2),
              Text(
                'VIDEO',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 8.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _audioChip(String url) {
    final playing = _playingUrl == url && _isPlaying;
    return GestureDetector(
      onTap: () => _toggleAudio(url),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
        decoration: BoxDecoration(
          color: playing ? _teal.withOpacity(0.12) : _surface,
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: playing ? _teal : Colors.transparent),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: const BoxDecoration(
                gradient: LinearGradient(colors: [_primary, _teal]),
                shape: BoxShape.circle,
              ),
              child: Icon(
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 16,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              playing ? 'Playing voice note…' : 'Voice note',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _ink,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // States
  // ---------------------------------------------------------------------------

  Widget _emptyFindings() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          boxShadow: _softShadow,
        ),
        child: Column(
          children: [
            Icon(Icons.inventory_2_outlined,
                size: 40, color: Colors.grey.shade400),
            const SizedBox(height: 10),
            Text(
              _statusFilter != null
                  ? 'No ${_statusLabel(_statusFilter!)} components'
                  : 'No inspected components recorded',
              style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
            ),
          ],
        ),
      ),
    );
  }

  Widget _errorState() {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.cloud_off_rounded, size: 52, color: Colors.grey.shade400),
          const SizedBox(height: 12),
          const Text(
            'Couldn\'t load the summary',
            style: TextStyle(
                fontSize: 15, fontWeight: FontWeight.w600, color: _ink),
          ),
          const SizedBox(height: 6),
          Text(
            'Check your connection and try again.',
            style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: _primary),
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Widget _shimmer() {
    Widget block(double h) => Container(
          height: h,
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            color: Colors.grey.shade300,
            borderRadius: BorderRadius.circular(18),
          ),
        );
    return Shimmer(
      duration: const Duration(seconds: 2),
      color: Colors.white,
      colorOpacity: 0.4,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(
          children: [block(150), block(110), block(70), block(180), block(180)],
        ),
      ),
    );
  }
}
