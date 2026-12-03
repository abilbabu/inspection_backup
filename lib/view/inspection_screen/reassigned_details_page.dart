import 'package:inspection/utils/custom_toast.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:inspection/controller/inspectionCard_controller.dart';
import 'package:inspection/controller/inspectionFormController.dart';
import 'package:inspection/controller/inspectionTypeDetails_controller.dart';
import 'package:inspection/controller/inspectionDetails_controller.dart';
import 'package:inspection/controller/inspectionSummaryPage_controller.dart';
import 'package:inspection/controller/jobCardDetails_controller.dart';
import 'package:inspection/controller/authentication_ controller.dart';
import 'package:inspection/utils/constant/appTextStyle_constants.dart';
import 'package:inspection/utils/constant/color_constants.dart';
import 'package:inspection/view/global_widgets/customAppBar.dart';
import 'dart:io';
import 'package:inspection/view/global_widgets/cameraCaptureScreen.dart';
import 'package:inspection/view/global_widgets/customButtonWidget.dart';
import 'package:inspection/view/global_widgets/fullScreenImage.dart';
import 'package:inspection/view/global_widgets/vehicleSummaryWidget.dart';
import 'package:inspection/view/inspection_screen/widgets/fullscreen_image_screen.dart';
import 'package:inspection/view/inspection_screen/widgets/inspection_card.dart';
import 'package:inspection/view/inspection_screen/widgets/inspection_fullscreenvideo.dart';
import 'package:inspection/view/inspection_screen/widgets/confirm_submission_dialog.dart';
import 'package:inspection/view/inspection_screen/widgets/inspection_review_confirmation_modal.dart';
import 'package:inspection/view/inspection_screen/inspection_summary_page.dart';

class ReassignedDetailsPage extends StatefulWidget {
  final int jobId;
  const ReassignedDetailsPage({super.key, required this.jobId});

  @override
  State<ReassignedDetailsPage> createState() => _ReassignedDetailsPageState();
}

class _ReassignedDetailsPageState extends State<ReassignedDetailsPage> {
  int userDepartment = 0;
  bool isLoading = true;
  final Set<int> _reInspectionTaskIds = {};
  final Set<int> _initialCompletedTaskIds = {};
  final Set<int> _tasksWithReTime = {};
  final TextEditingController _commentController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _commentFocusNode = FocusNode();
  bool _isSubmitting = false;

  final List<File> _technicianPhotos = [];
  final List<File> _technicianVideos = [];
  List<String> _existingTechnicianPhotos = [];
  List<String> _existingTechnicianVideos = [];

  @override
  void dispose() {
    _commentController.dispose();
    _commentFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await loadUserDepartment();
      await loadData();
    });
  }

  Future<void> loadUserDepartment() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      userDepartment =
          int.tryParse(prefs.getString("userDepartment") ?? "0") ?? 0;
    });
  }

  Future<void> loadData() async {
    if (!mounted) return;
    _commentController.clear();
    setState(() {
      isLoading = true;
    });
    try {
      final summaryCtrl = context.read<InspectionsummarypageController>();
      final detailsCtrl = context.read<InspectionTypeDetailsController>();
      final formCtrl = context.read<InspectionFormController>();
      final detailsCtrl2 = context.read<InspectionDetailsController>();
      final jobCardCtrl = context.read<JobcarddetailsController>();

      await summaryCtrl.getInspectionSummary(widget.jobId);
      _existingTechnicianPhotos = List.from(summaryCtrl.technicianImages);
      _existingTechnicianVideos = List.from(summaryCtrl.technicianVideos);

      final inspectionResponse = await detailsCtrl.getInspectionDetailsById(
        widget.jobId,
      );

      int inspectionFormId = summaryCtrl.vimIfMasterId ?? 0;
      await detailsCtrl.postInspectionTypeDetails(inspectionFormId);
      await detailsCtrl.getComponentList();
      await detailsCtrl2.loadLoginTechnicianId();
      await jobCardCtrl.postJobCardDetails(widget.jobId);

      if (inspectionResponse.success == true &&
          inspectionResponse.data != null) {
        final bool isCustom = (summaryCtrl.vimIfMasterId ?? 0) == 0;
        if (!isCustom) {
          detailsCtrl.applySavedInspection(
            inspectionResponse.data as Map<String, dynamic>,
            formCtrl,
          );
        } else {
          detailsCtrl.applySavedCustomInspection(
            inspectionResponse.data as Map<String, dynamic>,
            formCtrl,
          );
        }

        final data = inspectionResponse.data as Map<String, dynamic>;
        int jobStatus = summaryCtrl.jobStatus;
        final authCtrl = context.read<AuthenticationController>();
        if (jobStatus == 18 && authCtrl.isTechnician) {
          await detailsCtrl.changeStatus(jobId: widget.jobId, status: 11);
          if (!mounted) return;
          jobStatus = 11;
        }
        final inspections = data["inspections"] ?? [];
        _reInspectionTaskIds.clear();
        _initialCompletedTaskIds.clear();
        _tasksWithReTime.clear();

        // Collect all tasks that have explicit re-inspection time allocated
        for (final inspection in inspections) {
          final completed = inspection["completedTasks"] as List? ?? [];
          for (final t in completed) {
            if (t is Map) {
              final double reTime = double.tryParse(
                    t["viReInspectionTime"]?.toString() ??
                        t["vi_re_inspection_time"]?.toString() ??
                        "",
                  ) ??
                  0.0;
              if (reTime > 0.0) {
                final rawId = t["viTaskId"] ?? t["itcId"] ?? t["taskId"] ?? t["viInspectionTaskId"];
                final int? id = rawId is num ? rawId.toInt() : int.tryParse(rawId?.toString() ?? "");
                if (id != null) _tasksWithReTime.add(id);
              }
            }
          }
        }

        // For custom inspections: accurately record all original inspection components and identify initial custom run
        int firstCustomIdx = -1;
        if (isCustom) {
          for (int i = 0; i < inspections.length; i++) {
            final master = inspections[i]["master"] ?? {};
            final int vimInspectionType = master["vimInspectionType"] is num
                ? (master["vimInspectionType"] as num).toInt()
                : int.tryParse(master["vimInspectionType"]?.toString() ?? "") ?? 0;
            final dynamic vimIfMasterId = master["vimIfMasterId"];
            if (vimInspectionType != 0 && (vimIfMasterId == null || vimIfMasterId == 0)) {
              firstCustomIdx = i;
              break;
            }
          }
          for (final list in summaryCtrl.groupedItems.values) {
            for (final item in list) {
              if (item.taskId != null) {
                _initialCompletedTaskIds.add(item.taskId!);
              }
            }
          }
        }

        final Set<int> approvedReInspectionTaskIds = {};
        for (final list in summaryCtrl.groupedItems.values) {
          for (final item in list) {
            if (item.taskId == null) continue;
            final bool isReInsp = item.viReInspection || _tasksWithReTime.contains(item.taskId!);
            if (isReInsp) {
              if (isCustom) {
                final status = item.originalStatus ?? item.status;
                // For Custom Inspection: strictly only Replace and Repair items are eligible for re-inspection
                if (status != InspectionStatus.replace && status != InspectionStatus.repair) {
                  continue;
                }
              }
              approvedReInspectionTaskIds.add(item.taskId!);
            }
          }
        }
        _reInspectionTaskIds.addAll(approvedReInspectionTaskIds);
        if (!isCustom) {
          _reInspectionTaskIds.addAll(_tasksWithReTime);
        }

        // For custom inspections: only identify approved tasks from subsequent re-inspection runs (i > firstCustomIdx)
        final Set<int> customReInspectionTaskIds = {};
        if (isCustom && firstCustomIdx != -1) {
          for (int i = firstCustomIdx + 1; i < inspections.length; i++) {
            final inspection = inspections[i];
            final master = inspection["master"] ?? {};
            final int vimInspectionType = master["vimInspectionType"] is num
                ? (master["vimInspectionType"] as num).toInt()
                : int.tryParse(master["vimInspectionType"]?.toString() ?? "") ?? 0;
            final dynamic vimIfMasterId = master["vimIfMasterId"];
            if (vimInspectionType == 2 &&
                (vimIfMasterId == null || vimIfMasterId == 0)) {
              final List reTasks = [];
              if (inspection["completedTasks"] is List) {
                reTasks.addAll(inspection["completedTasks"]);
              }
              final rawIT = inspection["inspectionTasks"];
              if (rawIT is List) {
                for (final item in rawIT) {
                  if (item is Map) {
                    if (item["tasks"] is List) {
                      reTasks.addAll(item["tasks"]);
                    } else {
                      reTasks.add(item);
                    }
                  }
                }
              }
              for (final t in reTasks) {
                if (t is Map) {
                  final rawId = t["viTaskId"] ?? t["itcId"] ?? t["taskId"] ?? t["viInspectionTaskId"];
                  final int? tid = rawId is num ? rawId.toInt() : int.tryParse(rawId?.toString() ?? "");
                  if (tid != null) {
                    final bool isPoor = t["viPoor"] == true || t["viPoor"] == 1 || t["viPoor"]?.toString() == "true";
                    final bool isGood = t["viGood"] == true || t["viGood"] == 1 || t["viGood"]?.toString() == "true";
                    final bool isNA = t["viNotApplicable"] == true || t["viNotApplicable"] == 1 || t["viNotApplicable"]?.toString() == "true";
                    final bool isReInsp = t["viReInspection"] == true || t["viReInspection"] == 1 || t["vi_re_inspection"] == true || t["vi_re_inspection"] == 1;
                    if (isPoor || isGood || isNA || !isReInsp) {
                      continue;
                    }
                    customReInspectionTaskIds.add(tid);
                  }
                }
              }
            }
          }
          _reInspectionTaskIds.addAll(customReInspectionTaskIds);
        }

        for (int i = 0; i < inspections.length; i++) {
          final inspection = inspections[i];
          final master = inspection["master"] ?? {};
          final int vimInspectionType = master["vimInspectionType"] is num
              ? (master["vimInspectionType"] as num).toInt()
              : int.tryParse(master["vimInspectionType"]?.toString() ?? "") ?? 0;
          final List completedTasks = [];
          if (inspection["completedTasks"] is List) {
            completedTasks.addAll(inspection["completedTasks"]);
          }
          final rawInspectionTasks = inspection["inspectionTasks"];
          if (rawInspectionTasks is List) {
            for (final item in rawInspectionTasks) {
              if (item is Map) {
                if (item["tasks"] is List) {
                  completedTasks.addAll(item["tasks"]);
                } else {
                  completedTasks.add(item);
                }
              }
            }
          }
          for (final savedTask in completedTasks) {
            if (savedTask is Map) {
              final rawId = savedTask["viTaskId"] ??
                  savedTask["itcId"] ??
                  savedTask["taskId"] ??
                  savedTask["viInspectionTaskId"];
              final int? taskId = rawId is num
                  ? rawId.toInt()
                  : int.tryParse(rawId?.toString() ?? "");
              if (taskId == null) continue;
              // Mark tasks from the initial run as initial completed
              if (i == 0 || vimInspectionType != 2 || (isCustom && (i == firstCustomIdx || i < inspections.length - 1))) {
                _initialCompletedTaskIds.add(taskId);
              }
              final double reTime =
                  double.tryParse(
                    savedTask["viReInspectionTime"]?.toString() ??
                        savedTask["vi_re_inspection_time"]?.toString() ??
                        "",
                  ) ??
                  0.0;
              final bool isReInsp = savedTask["viReInspection"] == true ||
                  savedTask["viReInspection"] == 1 ||
                  savedTask["viReInspection"]?.toString() == "true" ||
                  savedTask["viReInspection"]?.toString() == "1" ||
                  savedTask["vi_re_inspection"] == true ||
                  savedTask["vi_re_inspection"] == 1 ||
                  savedTask["vi_re_inspection"]?.toString() == "true" ||
                  savedTask["vi_re_inspection"]?.toString() == "1" ||
                  reTime > 0.0;
              if (!isCustom) {
                if (isReInsp || (i > 0 && vimInspectionType == 2)) {
                  if (approvedReInspectionTaskIds.contains(taskId) || (i > 0 && vimInspectionType == 2)) {
                    _reInspectionTaskIds.add(taskId);
                  }
                }
              }
            }
          }
        }

        final Set<int> reinspectedTaskIds = {};
        for (int i = 0; i < inspections.length; i++) {
          final inspection = inspections[i];
          final master = inspection["master"] ?? {};
          final int vimInspectionType = master["vimInspectionType"] is num
              ? (master["vimInspectionType"] as num).toInt()
              : int.tryParse(master["vimInspectionType"]?.toString() ?? "") ?? 0;
          // For custom inspections: tasks in the re-inspection run are what we
          // WANT to re-inspect, so do NOT add them to reinspectedTaskIds
          // (that set means "already done, don't clear").
          // Only skip clearing if this is a predefined inspection re-inspection run.
          final dynamic vimIfMasterId = master["vimIfMasterId"];
          final bool isThisRunCustom =
              (vimIfMasterId == null || vimIfMasterId == 0) &&
              vimInspectionType != 0;
          if ((i > 0 || vimInspectionType == 2) && !(isCustom && isThisRunCustom && vimInspectionType == 2)) {
            final List completedTasks = [];
            if (inspection["completedTasks"] is List) {
              completedTasks.addAll(inspection["completedTasks"]);
            }
            final rawInspectionTasks = inspection["inspectionTasks"];
            if (rawInspectionTasks is List) {
              for (final item in rawInspectionTasks) {
                if (item is Map) {
                  if (item["tasks"] is List) {
                    completedTasks.addAll(item["tasks"]);
                  } else {
                    completedTasks.add(item);
                  }
                }
              }
            }
            for (final savedTask in completedTasks) {
              if (savedTask is Map) {
                final rawId = savedTask["viTaskId"] ??
                    savedTask["itcId"] ??
                    savedTask["taskId"] ??
                    savedTask["viInspectionTaskId"];
                final int? taskId = rawId is num
                    ? rawId.toInt()
                    : int.tryParse(rawId?.toString() ?? "");
                if (taskId != null) {
                  reinspectedTaskIds.add(taskId);
                }
              }
            }
          }
        }
        for (final taskId in _reInspectionTaskIds) {
          if (!reinspectedTaskIds.contains(taskId)) {
            formCtrl.prepareTaskForReInspection(taskId);
          }
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  bool _canPop = false;

  Future<bool> _showExitConfirmation() async {
    final result = await ConfirmSubmissionDialog.showDiscard(context);
    return result ?? false;
  }

  void _handleBackNavigation() async {
    if (_canPop) return;
    final shouldExit = await _showExitConfirmation();
    if (!shouldExit || !mounted) return;
    setState(() {
      _canPop = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (context.canPop()) {
        context.pop();
      } else {
        context.go("/home");
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final summaryCtrl = context.watch<InspectionsummarypageController>();
    final detailsCtrl = context.watch<InspectionTypeDetailsController>();
    final formCtrl = context.watch<InspectionFormController>();
    final detailsCtrl2 = context.watch<InspectionDetailsController>();
    final jobCardCtrl = context.watch<JobcarddetailsController>();

    final int jobStatus = summaryCtrl.jobStatus;
    final bool isTechnicianAssigned = jobCardCtrl.isTechnicianAssigned == true &&
        jobCardCtrl.assignedTechnicianName != null &&
        jobCardCtrl.assignedTechnicianName!.trim().isNotEmpty;

    final authCtrl = context.watch<AuthenticationController>();
    final bool showEditable = (authCtrl.isTechnician) ||
        ((authCtrl.isAdmin) &&
            (jobStatus == 18 || jobStatus == 11));

    final bool showAssignment = (authCtrl.isSupervisor || authCtrl.isJobController) ||
        ((authCtrl.isAdmin) &&
            (jobStatus != 18 && jobStatus != 11));

    final bool isAllChecklistSaved = _isAllChecklistSaved(formCtrl);
    final int totalReInspectionTasks = _reInspectionTaskIds.length;
    final int savedReInspectionCount = _reInspectionTaskIds
        .where((id) => formCtrl.isTaskSaved(id))
        .length;

    return PopScope(
      canPop: _canPop,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        _handleBackNavigation();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: CustomAppBar(
          title: "Re-Inspection Details",
          onBackPress: _handleBackNavigation,
        ),
        body: isLoading
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    VehicleSummaryWidget(jobId: widget.jobId),
                    const SizedBox(height: 16),
                    _buildCommentsSummaryCard(summaryCtrl),
                    if (isTechnicianAssigned && [18, 11, 12].contains(jobStatus)) ...[
                      const SizedBox(height: 16),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: ColorConstants.greenColor.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: ColorConstants.greenColor),
                        ),
                        child: Center(
                          child: Text(
                            "Assigned Technician : ${jobCardCtrl.assignedTechnicianName?.split(' ').map((word) => word.isNotEmpty ? '${word[0].toUpperCase()}${word.substring(1).toLowerCase()}' : '').join(' ')}",
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              color: ColorConstants.greenColor,
                            ),
                          ),
                        ),
                      ),
                      if (authCtrl.canAssignInspection) ...[
                        if ([4, 5, 18, 11].contains(jobStatus)) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              icon: const Icon(Icons.sync_alt, color: Colors.white, size: 18),
                              label: const Text(
                                "REASSIGN TECHNICIAN",
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: Colors.white,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: ColorConstants.textBlueColor,
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              onPressed: () async {
                                await showReassignTechnicianBottomSheet(context);
                              },
                            ),
                          ),
                        ] else if ([6, 12].contains(jobStatus)) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              icon: const Icon(Icons.block, color: Colors.grey, size: 18),
                              label: const Text(
                                "Reassignment unavailable",
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: Colors.grey,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.grey.shade200,
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              onPressed: null,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            "Reassignment is unavailable because the inspection has been completed.",
                            style: TextStyle(fontSize: 12, color: Colors.redAccent, fontWeight: FontWeight.w500),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ],
                    ],
                    const SizedBox(height: 16),
                    if (showAssignment) ...[
                      _buildReadOnlyReInspectionList(summaryCtrl),
                      if (![18, 11, 12].contains(jobStatus)) ...[
                        const SizedBox(height: 24),
                        CustomButtonWidget(
                          text: "ASSIGN TECHNICIAN",
                          textSize: 16,
                          onPressed: () =>
                              showTechnicianBottomSheet(context, detailsCtrl2),
                        ),
                      ],
                    ] else if (showEditable) ...[
                      _buildReadOnlyReInspectionList(summaryCtrl),
                      const SizedBox(height: 20),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            "Re-Inspection Checklist Items",
                            style: ApptextstyleConstants.mediumText(
                              color: ColorConstants.textBlueColor,
                              fontSize: 16,
                            ),
                          ),
                          if (_reInspectionTaskIds.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: isAllChecklistSaved
                                    ? ColorConstants.greenColor.withOpacity(0.12)
                                    : Colors.orange.withOpacity(0.12),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isAllChecklistSaved
                                      ? ColorConstants.greenColor
                                      : Colors.orange,
                                  width: 1,
                                ),
                              ),
                              child: Text(
                                "$savedReInspectionCount / $totalReInspectionTasks Saved",
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: isAllChecklistSaved
                                      ? ColorConstants.greenColor
                                      : Colors.orange.shade800,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 44,
                        child: TextField(
                          controller: _searchController,
                          onChanged: (value) {
                            detailsCtrl.searchAssignedComponents(
                              summaryCtrl.vimIfMasterId ?? 0,
                              value,
                            );
                          },
                          decoration: InputDecoration(
                            hintText: "Search components...",
                            hintStyle: TextStyle(
                              color: Colors.grey.shade500,
                              fontSize: 14,
                            ),
                            prefixIcon: Icon(
                              Icons.search,
                              color: Colors.grey.shade600,
                              size: 20,
                            ),
                            suffixIcon: detailsCtrl.isSearchingAssigned
                                ? const Padding(
                                    padding: EdgeInsets.all(12),
                                    child: SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        valueColor: AlwaysStoppedAnimation<Color>(
                                          Colors.grey,
                                        ),
                                      ),
                                    ),
                                  )
                                : _searchController.text.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(
                                          Icons.clear,
                                          color: Colors.grey,
                                          size: 20,
                                        ),
                                        onPressed: () {
                                          _searchController.clear();
                                          detailsCtrl.searchAssignedComponents(
                                            summaryCtrl.vimIfMasterId ?? 0,
                                            "",
                                          );
                                        },
                                      )
                                    : null,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 8,
                              horizontal: 12,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(
                                color: Colors.grey.shade300,
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(
                                color: Colors.grey.shade300,
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(
                                color: ColorConstants.activecolor,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      _buildEditableReInspectionList(
                        detailsCtrl,
                        formCtrl,
                        summaryCtrl,
                      ),
                      const SizedBox(height: 16),
                      CustomButtonTwo(
                        text: "+ ADD COMPONENT",
                        onPressed: () {
                          _showGeneralInspectionBottomSheet(
                            context,
                            detailsCtrl,
                          );
                        },
                      ),
                      const SizedBox(height: 20),
                      _buildTechnicianCommentsField(),
                      if (!isAllChecklistSaved && _reInspectionTaskIds.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.amber.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.amber.shade300),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.info_outline,
                                color: Colors.amber.shade800,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  "Please complete and save all re-inspection checklist items ($savedReInspectionCount of $totalReInspectionTasks saved) before submitting.",
                                  style: TextStyle(
                                    color: Colors.amber.shade900,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 24),
                      GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: (!isAllChecklistSaved && !_isSubmitting)
                            ? () => _showPendingChecklistWarning(
                                  detailsCtrl,
                                  formCtrl,
                                  summaryCtrl,
                                )
                            : null,
                        child: CustomButtonWidget(
                          text: _isSubmitting
                              ? "Please wait..."
                              : "SUBMIT RE-INSPECTION REPORT",
                          textSize: 16,
                          textColor: Colors.white,
                          isDisabled: _isSubmitting || !isAllChecklistSaved,
                          showLoader: _isSubmitting,
                          onPressed: (_isSubmitting || !isAllChecklistSaved)
                              ? null
                              : () => _submitReInspectionReport(
                                  detailsCtrl,
                                  formCtrl,
                                  summaryCtrl,
                                ),
                        ),
                      ),
                    ] else ...[
                      _buildReadOnlyReInspectionList(summaryCtrl),
                    ],
                    const SizedBox(height: 30),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildCommentsSummaryCard(
    InspectionsummarypageController summaryCtrl,
  ) {
    final String techComm = summaryCtrl.previousTechnicianComment.trim().isEmpty
        ? (summaryCtrl.technicianComment.trim().isEmpty ? "" : summaryCtrl.technicianComment)
        : summaryCtrl.previousTechnicianComment;

    final String supComm = summaryCtrl.previousSupervisorComment.trim().isEmpty
        ? (summaryCtrl.supervisorComment.trim().isEmpty ? "" : summaryCtrl.supervisorComment)
        : summaryCtrl.previousSupervisorComment;

    final String saComm = summaryCtrl.previousSaComment.trim().isEmpty
        ? (summaryCtrl.saComment.trim().isEmpty ? "" : summaryCtrl.saComment)
        : summaryCtrl.previousSaComment;

    return Card(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Colors.black12),
      ),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Previous Feedback Summary",
              style: ApptextstyleConstants.mediumText(
                color: ColorConstants.textBlueColor,
                fontSize: 15,
              ),
            ),
            const Divider(height: 20),
            _buildCommentRow(
              "Technician Comment",
              techComm,
            ),
            if (summaryCtrl.previousTechnicianImages.isNotEmpty ||
                summaryCtrl.previousTechnicianVideos.isNotEmpty) ...[
              const SizedBox(height: 8),
              _buildFeedbackMediaRow(
                context,
                summaryCtrl.previousTechnicianImages,
                summaryCtrl.previousTechnicianVideos,
              ),
            ],
            const SizedBox(height: 12),
            _buildCommentRow(
              "Supervisor Comment",
              supComm,
            ),
            const SizedBox(height: 12),
            _buildCommentRow("Service Advisor Comment", saComm),
          ],
        ),
      ),
    );
  }

  Widget _buildFeedbackMediaRow(
    BuildContext context,
    List<String> images,
    List<String> videos,
  ) {
    return SizedBox(
      height: 70,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          ...images.map((url) => Padding(
                padding: const EdgeInsets.only(right: 8.0),
                child: GestureDetector(
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => FullScreenImage(
                          imageUrl: url,
                          label: "Technician Comment Photo",
                        ),
                      ),
                    );
                  },
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: 65,
                      height: 65,
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.blueGrey.shade200),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Image.network(
                        url,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const Center(
                          child: Icon(Icons.broken_image, color: Colors.grey, size: 24),
                        ),
                      ),
                    ),
                  ),
                ),
              )),
          ...videos.map((url) => Padding(
                padding: const EdgeInsets.only(right: 8.0),
                child: GestureDetector(
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => InspectionFullScreenVideo(
                          videoUrl: url,
                          label: "Technician Comment Video",
                        ),
                      ),
                    );
                  },
                  child: Container(
                    width: 65,
                    height: 65,
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.blueGrey.shade300),
                    ),
                    child: const Stack(
                      alignment: Alignment.center,
                      children: [
                        Icon(
                          Icons.play_circle_fill,
                          color: Colors.white,
                          size: 30,
                        ),
                        Positioned(
                          bottom: 3,
                          child: Text(
                            "VIDEO",
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )),
        ],
      ),
    );
  }

  Widget _buildCommentRow(String title, String content) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 13,
            color: Colors.grey,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          content.isEmpty ? "No comments provided" : content,
          style: TextStyle(
            fontSize: 14,
            color: content.isEmpty ? Colors.grey.shade400 : Colors.black87,
            fontStyle: content.isEmpty ? FontStyle.italic : FontStyle.normal,
          ),
        ),
      ],
    );
  }

  Widget _buildReadOnlyReInspectionList(
    InspectionsummarypageController summaryController,
  ) {
    final formCtrl = context.watch<InspectionFormController>();
    final detailsCtrl = context.watch<InspectionTypeDetailsController>();

    final allSummaryItems = summaryController.groupedItems.values
        .expand((list) => list)
        .toList();

    final Set<int> processedTaskIds = {};
    final List<InspectionItem> originalReInspectionItems = [];
    final List<InspectionItem> newlyAddedSummaryItems = [];

    final bool isCustom =
        summaryController.vimIfMasterId == null ||
        summaryController.vimIfMasterId == 0;

    for (final item in allSummaryItems) {
      if (item.taskId == null) continue;
      final bool isReInspItem = item.viReInspection ||
          _reInspectionTaskIds.contains(item.taskId!) ||
          _tasksWithReTime.contains(item.taskId!);
      if (!isReInspItem) continue;

      if (isCustom) {
        // In Custom Inspection: display only explicitly approved re-inspection items (Replace and Repair)
        if (!_reInspectionTaskIds.contains(item.taskId!)) continue;
        final status = item.originalStatus ?? item.status;
        if (status != InspectionStatus.replace && status != InspectionStatus.repair) {
          continue;
        }
      }

      processedTaskIds.add(item.taskId!);
      final bool isOriginal = _initialCompletedTaskIds.contains(item.taskId!) ||
          item.originalStatus != null;

      if (isOriginal) {
        originalReInspectionItems.add(item);
      } else {
        newlyAddedSummaryItems.add(item);
      }
    }

    originalReInspectionItems.sort((a, b) {
      int getWeight(InspectionStatus status) {
        if (status == InspectionStatus.replace) return 0;
        if (status == InspectionStatus.repair) return 1;
        if (status == InspectionStatus.poor) return 2;
        return 3;
      }

      return getWeight(
        a.originalStatus ?? a.status,
      ).compareTo(getWeight(b.originalStatus ?? b.status));
    });

    final List<Map<String, dynamic>> extraNewlyAdded = [];
    final Set<int> candidateTaskIds = Set.from(formCtrl.savedTaskIds);
    for (final tid in _reInspectionTaskIds) {
      if (!processedTaskIds.contains(tid)) {
        candidateTaskIds.add(tid);
      }
    }
    for (final taskId in candidateTaskIds) {
      if (!processedTaskIds.contains(taskId) &&
          !_initialCompletedTaskIds.contains(taskId)) {
        processedTaskIds.add(taskId);
        Map<String, dynamic>? componentData;
        for (final task in detailsCtrl.allTaskComponents) {
          final id = task["itcId"];
          final int idInt = id is num ? id.toInt() : int.tryParse(id?.toString() ?? "") ?? 0;
          if (idInt == taskId) {
            componentData = task;
            break;
          }
        }
        if (componentData == null) {
          for (final entry in detailsCtrl.groupedTasks.entries) {
            for (final t in entry.value) {
              final comp = t["components"];
              final id = comp?["itcId"];
              final int idInt = id is num ? id.toInt() : int.tryParse(id?.toString() ?? "") ?? 0;
              if (idInt == taskId) {
                componentData = comp;
                break;
              }
            }
            if (componentData != null) break;
          }
        }

        final taskSavedData = formCtrl.getTaskById(taskId);
        final String title = componentData?["itcName"]?.toString() ?? "Component #$taskId";
        final String assemblyDesc = componentData?["assemblyCodeDesc"]?.toString().trim() ?? "";
        final String assemblyName = componentData?["assemblyCodeName"]?.toString().trim() ?? "";
        final String repairGroup = componentData?["repairGroupName"]?.toString().trim() ?? "";

        String category = "";
        if (assemblyDesc.isNotEmpty && assemblyDesc != "D") {
          category = assemblyDesc;
        } else if (assemblyName.isNotEmpty && assemblyName != "D") {
          category = assemblyName;
        } else if (repairGroup.isNotEmpty && repairGroup != "D") {
          category = repairGroup;
        }

        InspectionStatus status = InspectionStatus.repair;
        if (componentData != null) {
          if (componentData["viReplace"] == true || componentData["viReplace"] == 1 || componentData["viReplace"]?.toString() == "true") {
            status = InspectionStatus.replace;
          } else if (componentData["viRepair"] == true || componentData["viRepair"] == 1 || componentData["viRepair"]?.toString() == "true") {
            status = InspectionStatus.repair;
          }
        }
        if (taskSavedData != null && taskSavedData.condition != null) {
          final cond = taskSavedData.condition!.toLowerCase();
          if (cond == "good") {
            status = InspectionStatus.good;
          } else if (cond == "repair") {
            status = InspectionStatus.repair;
          } else if (cond == "replace") {
            status = InspectionStatus.replace;
          } else if (cond == "poor") {
            status = InspectionStatus.poor;
          } else if (cond == "n/a") {
            status = InspectionStatus.na;
          }
        }

        extraNewlyAdded.add({
          "title": title,
          "category": category,
          "status": status,
          "taskId": taskId,
        });
      }
    }

    if (originalReInspectionItems.isEmpty &&
        newlyAddedSummaryItems.isEmpty &&
        extraNewlyAdded.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 20),
        Text(
          "Items Requesting Re-Inspection",
          style: ApptextstyleConstants.mediumText(
            color: ColorConstants.textBlueColor,
            fontSize: 16,
          ),
        ),
        const SizedBox(height: 8),
        Table(
          columnWidths: const {0: FlexColumnWidth(3), 1: FlexColumnWidth(2)},
          border: TableBorder.all(
            color: Colors.grey.shade300,
            width: 1,
            borderRadius: BorderRadius.circular(8),
          ),
          children: [
            TableRow(
              decoration: BoxDecoration(color: Colors.grey.shade100),
              children: const [
                Padding(
                  padding: EdgeInsets.all(10.0),
                  child: Text(
                    "Component",
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.all(10.0),
                  child: Text(
                    "Original Status",
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                ),
              ],
            ),
            ...originalReInspectionItems.map((item) {
              final originalStatus = item.originalStatus ?? item.status;
              return TableRow(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(10.0),
                    child: Text(
                      (item.category.isNotEmpty && item.category != "D")
                          ? "${item.title} (${item.category})"
                          : item.title,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(10.0),
                    child: Text(
                      originalStatus.name.toUpperCase(),
                      style: TextStyle(
                        color: originalStatus == InspectionStatus.replace
                            ? Colors.red
                            : originalStatus == InspectionStatus.repair
                                ? Colors.orange
                                : originalStatus == InspectionStatus.poor
                                    ? Colors.amber.shade800
                                    : Colors.blue,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              );
            }),
            ...newlyAddedSummaryItems.map((item) {
              final displayStatus = item.originalStatus ?? item.status;
              return TableRow(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(10.0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            (item.category.isNotEmpty && item.category != "D")
                                ? "${item.title} (${item.category})"
                                : item.title,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: ColorConstants.greenColor.withOpacity(0.15),
                            border: Border.all(
                              color: ColorConstants.greenColor,
                              width: 1,
                            ),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text(
                            "NEW",
                            style: TextStyle(
                              color: ColorConstants.greenColor,
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(10.0),
                    child: Text(
                      displayStatus.name.toUpperCase(),
                      style: TextStyle(
                        color: displayStatus == InspectionStatus.replace
                            ? Colors.red
                            : displayStatus == InspectionStatus.repair
                                ? Colors.orange
                                : displayStatus == InspectionStatus.poor
                                    ? Colors.amber.shade800
                                    : Colors.blue,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              );
            }),
            ...extraNewlyAdded.map((item) {
              final InspectionStatus displayStatus =
                  item["status"] as InspectionStatus;
              final String title = item["title"] as String;
              final String category = item["category"] as String;
              return TableRow(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(10.0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            (category.isNotEmpty && category != "D")
                                ? "$title ($category)"
                                : title,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: ColorConstants.greenColor.withOpacity(0.15),
                            border: Border.all(
                              color: ColorConstants.greenColor,
                              width: 1,
                            ),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text(
                            "NEW",
                            style: TextStyle(
                              color: ColorConstants.greenColor,
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(10.0),
                    child: Text(
                      displayStatus.name.toUpperCase(),
                      style: TextStyle(
                        color: displayStatus == InspectionStatus.replace
                            ? Colors.red
                            : displayStatus == InspectionStatus.repair
                                ? Colors.orange
                                : displayStatus == InspectionStatus.poor
                                    ? Colors.amber.shade800
                                    : Colors.blue,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              );
            }),
          ],
        ),
      ],
    );
  }

  Widget _buildEditableReInspectionList(
    InspectionTypeDetailsController controller,
    InspectionFormController formController,
    InspectionsummarypageController summaryCtrl,
  ) {
    final List<Map<String, dynamic>> visibleTasks = [];
    final bool isCustom =
        summaryCtrl.vimIfMasterId == null || summaryCtrl.vimIfMasterId == 0;

    if (isCustom) {
      for (final task in controller.allTaskComponents) {
        final taskId = task["itcId"];
        if (taskId != null) {
          final int idInt = taskId is num ? taskId.toInt() : int.tryParse(taskId.toString()) ?? 0;
          final isReInspectionItem = _reInspectionTaskIds.contains(idInt);
          final isSaved = formController.isTaskSaved(idInt);
          final isNewComponent =
              !_initialCompletedTaskIds.contains(idInt) && isSaved;
          // In Custom Inspection: strictly only approved re-inspection items and truly newly added components are allowed.
          // Initial inspection items that were NOT approved for re-inspection (such as Poor condition items) must never appear.
          if (_initialCompletedTaskIds.contains(idInt) && !isReInspectionItem) {
            continue;
          }
          if (isReInspectionItem || isNewComponent) {
            visibleTasks.add(Map<String, dynamic>.from(task));
          }
        }
      }
    } else {
      final Set<int> addedTaskIds = {};
      for (final entry in controller.groupedTasks.entries) {
        final rawTasks = entry.value;
        for (final task in rawTasks) {
          final components = task["components"];
          final taskId = components?["itcId"];
          if (taskId != null) {
            final int idInt = taskId is num ? taskId.toInt() : int.tryParse(taskId.toString()) ?? 0;
            final isReInspectionItem = _reInspectionTaskIds.contains(idInt);
            final isSaved = formController.isTaskSaved(idInt);
            final isNewComponent =
                !_initialCompletedTaskIds.contains(idInt) && isSaved;
            if (isReInspectionItem || isNewComponent) {
              visibleTasks.add(Map<String, dynamic>.from(task));
              addedTaskIds.add(idInt);
            }
          }
        }
      }
      for (final task in controller.allTaskComponents) {
        final taskId = task["itcId"];
        if (taskId != null) {
          final int idInt = taskId is num ? taskId.toInt() : int.tryParse(taskId.toString()) ?? 0;
          if (!addedTaskIds.contains(idInt)) {
            final isReInspectionItem = _reInspectionTaskIds.contains(idInt);
            final isSaved = formController.isTaskSaved(idInt);
            final isNewComponent =
                !_initialCompletedTaskIds.contains(idInt) && isSaved;
            if (isReInspectionItem || isNewComponent) {
              visibleTasks.add({"components": Map<String, dynamic>.from(task)});
              addedTaskIds.add(idInt);
            }
          }
        }
      }
    }

    final String query = _searchController.text.trim().toLowerCase();
    final List<Map<String, dynamic>> filteredTasks = query.isEmpty
        ? visibleTasks
        : visibleTasks.where((task) {
            final components = isCustom ? task : (task["components"] ?? task);
            final name = (components["itcName"] ?? "").toString().toLowerCase();
            return name.contains(query);
          }).toList();

    if (filteredTasks.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Center(
          child: Text(
            _searchController.text.isNotEmpty
                ? "No items found"
                : "No re-inspection items assigned.",
            style: const TextStyle(color: Colors.grey, fontStyle: FontStyle.italic),
          ),
        ),
      );
    }

    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: filteredTasks.length,
      itemBuilder: (context, index) {
        final task = filteredTasks[index];
        final bool isCustom =
            summaryCtrl.vimIfMasterId == null || summaryCtrl.vimIfMasterId == 0;
        final components = isCustom ? task : task["components"];
        final categoryId = isCustom
            ? (components["itcCategoryId"] ?? 0)
            : (task["categoryId"] ?? 0);
        final formId = summaryCtrlMasterId();

        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: ChangeNotifierProvider(
            key: ValueKey(components["itcId"]),
            create: (_) => InspectioncardController(),
            child: InspectionCard(
              categoryId: categoryId,
              jobid: widget.jobId,
              taskid: components["itcId"],
              formid: formId,
              title: components["itcName"],
              inspectionTaskGoodFlag: components["allowGood"] ?? false,
              inspectionTaskRepairFlag: components["allowRepair"] ?? false,
              inspectionTaskReplaceFlag: components["allowReplace"] ?? false,
              inspectionTaskPoorFlag: components["allowPoor"] ?? false,
              inspectionTaskNotApplicable:
                  components["allowNotApplicable"] ?? false,
              inspectionTaskPhotoFlag: components["allowPhoto"] ?? false,
              inspectionTaskAudioFlag: components["allowAudio"] ?? false,
              inspectionTaskInstruction: components["instructionText"],
              inspectionPhotoMandatory: components["photoMandatory"] ?? false,
              inspectionAudioMandatory: components["audioMandatory"] ?? false,
              allowMultipleImage: components["allowMultipleImage"] == true,
              allowVideo: components["allowVideo"] == true,
              assemblyCodeName:
                  components["assemblyCodeName"]?.toString() ?? "",
              assemblyCodeDesc:
                  components["assemblyCodeDesc"]?.toString() ?? "",
              repairGroupName: components["repairGroupName"]?.toString() ?? "",
              repairGroupDesc: components["repairGroupDesc"]?.toString() ?? "",
              inspectionTypeid: summaryCtrl.vimInspectionTypeId ?? 2,
              isReInspection: true,
            ),
          ),
        );
      },
    );
  }

  int summaryCtrlMasterId() {
    final summaryCtrl = context.read<InspectionsummarypageController>();
    return summaryCtrl.vimIfMasterId ?? 0;
  }

  Widget _buildTechnicianCommentsField() {
    return ChangeNotifierProvider(
      create: (_) => InspectionsummarypageController(),
      child: Consumer<InspectionsummarypageController>(
        builder: (context, cardController, _) {
          return Card(
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: Colors.black12),
            ),
            elevation: 2,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        "Re-Inspection Additional Comments",
                        style: ApptextstyleConstants.mediumText(
                          color: ColorConstants.textBlueColor,
                          fontSize: 14,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(
                          Icons.camera_alt,
                          color: ColorConstants.textBlueColor,
                          size: 22,
                        ),
                        tooltip: "Add Photo",
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        onPressed: () async {
                          if (_technicianPhotos.length + _existingTechnicianPhotos.length >= 3) {
                            CustomToast.showWarning(context, "Maximum 3 images can be uploaded as technician comments");
                            return;
                          }
                          final dynamic result = await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const CameraCaptureScreen(isVideo: false),
                            ),
                          );
                          if (result != null) {
                            File? file;
                            if (result is Map) {
                              file = result['file'];
                            } else if (result is File) {
                              file = result;
                            }
                            if (file != null && mounted) {
                              if (_technicianPhotos.length + _existingTechnicianPhotos.length >= 3) {
                                CustomToast.showWarning(context, "Maximum 3 images can be uploaded as technician comments");
                                return;
                              }
                              setState(() {
                                _technicianPhotos.add(file!);
                              });
                            }
                          }
                        },
                      ),
                      const SizedBox(width: 14),
                      IconButton(
                        icon: const Icon(
                          Icons.videocam,
                          color: ColorConstants.textBlueColor,
                          size: 24,
                        ),
                        tooltip: "Add Video",
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        onPressed: () async {
                          if (_technicianVideos.length + _existingTechnicianVideos.length >= 1) {
                            CustomToast.showWarning(context, "Maximum 1 video can be uploaded as technician comments");
                            return;
                          }
                          final dynamic result = await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const CameraCaptureScreen(isVideo: true),
                            ),
                          );
                          if (result != null) {
                            File? file;
                            if (result is Map) {
                              file = result['file'];
                            } else if (result is File) {
                              file = result;
                            }
                            if (file != null && mounted) {
                              if (_technicianVideos.length + _existingTechnicianVideos.length >= 1) {
                                CustomToast.showWarning(context, "Maximum 1 video can be uploaded as technician comments");
                                return;
                              }
                              setState(() {
                                _technicianVideos.add(file!);
                              });
                            }
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  Stack(
                    alignment: Alignment.topRight,
                    children: [
                      TextField(
                        controller: _commentController,
                        focusNode: _commentFocusNode,
                        enabled: !_isSubmitting,
                        maxLines: 4,
                        decoration: InputDecoration(
                          hintText: "Enter inspection comments...",
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          contentPadding: const EdgeInsets.fromLTRB(
                            12,
                            12,
                            50,
                            12,
                          ),
                        ),
                      ),

                      Consumer<InspectionsummarypageController>(
                        builder: (context, speechController, child) {
                          return Positioned(
                            right: 8,
                            top: 8,
                            child: speechController.isListening
                                ? _buildSmallWaveMic(speechController)
                                : IconButton(
                                    icon: const Icon(
                                      Icons.mic_none,
                                      color: Colors.green,
                                    ),
                                    onPressed: () async {
                                      await speechController.startListening(
                                        controller: _commentController,
                                        context: context,
                                      );
                                    },
                                  ),
                          );
                        },
                      ),
                    ],
                  ),
                  _buildReInspectionMediaStrip(),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildReInspectionMediaStrip() {
    final hasMedia = _technicianPhotos.isNotEmpty ||
        _existingTechnicianPhotos.isNotEmpty ||
        _technicianVideos.isNotEmpty ||
        _existingTechnicianVideos.isNotEmpty;
    if (!hasMedia) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 10.0),
      child: SizedBox(
        height: 75,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            // Newly captured photos
            ..._technicianPhotos.asMap().entries.map((entry) {
              final idx = entry.key;
              final file = entry.value;
              return Padding(
                padding: const EdgeInsets.only(right: 8.0),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    GestureDetector(
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => FullScreenImageScreen(
                              imageFile: file,
                              isReadOnly: true,
                            ),
                          ),
                        );
                      },
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          width: 65,
                          height: 65,
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.blue.shade200),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Image.file(file, fit: BoxFit.cover),
                        ),
                      ),
                    ),
                    Positioned(
                      top: -6,
                      right: -6,
                      child: GestureDetector(
                        onTap: () {
                          setState(() {
                            _technicianPhotos.removeAt(idx);
                          });
                        },
                        child: const CircleAvatar(
                          radius: 10,
                          backgroundColor: Colors.red,
                          child: Icon(Icons.close, size: 12, color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),

            // Existing uploaded photos
            ..._existingTechnicianPhotos.asMap().entries.map((entry) {
              final idx = entry.key;
              final url = entry.value;
              return Padding(
                padding: const EdgeInsets.only(right: 8.0),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    GestureDetector(
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => FullScreenImage(
                              imageUrl: url,
                              label: "Technician Photo",
                            ),
                          ),
                        );
                      },
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          width: 65,
                          height: 65,
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.blue.shade200),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Image.network(
                            url,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Center(
                              child: Icon(Icons.broken_image, size: 20, color: Colors.grey),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: -6,
                      right: -6,
                      child: GestureDetector(
                        onTap: () {
                          setState(() {
                            _existingTechnicianPhotos.removeAt(idx);
                          });
                        },
                        child: const CircleAvatar(
                          radius: 10,
                          backgroundColor: Colors.red,
                          child: Icon(Icons.close, size: 12, color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),

            // Newly captured videos
            ..._technicianVideos.asMap().entries.map((entry) {
              final idx = entry.key;
              final file = entry.value;
              return Padding(
                padding: const EdgeInsets.only(right: 8.0),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    GestureDetector(
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => InspectionFullScreenVideo(
                              videoUrl: file.path,
                              label: "Technician Video",
                            ),
                          ),
                        );
                      },
                      child: Container(
                        width: 65,
                        height: 65,
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.blue.shade200),
                        ),
                        child: const Stack(
                          alignment: Alignment.center,
                          children: [
                            Icon(Icons.play_circle_fill, color: Colors.white, size: 28),
                            Positioned(
                              bottom: 3,
                              child: Text(
                                "VIDEO",
                                style: TextStyle(color: Colors.white70, fontSize: 8, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      top: -6,
                      right: -6,
                      child: GestureDetector(
                        onTap: () {
                          setState(() {
                            _technicianVideos.removeAt(idx);
                          });
                        },
                        child: const CircleAvatar(
                          radius: 10,
                          backgroundColor: Colors.red,
                          child: Icon(Icons.close, size: 12, color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),

            // Existing uploaded videos
            ..._existingTechnicianVideos.asMap().entries.map((entry) {
              final idx = entry.key;
              final url = entry.value;
              return Padding(
                padding: const EdgeInsets.only(right: 8.0),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    GestureDetector(
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => InspectionFullScreenVideo(
                              videoUrl: url,
                              label: "Technician Video",
                            ),
                          ),
                        );
                      },
                      child: Container(
                        width: 65,
                        height: 65,
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.blue.shade200),
                        ),
                        child: const Stack(
                          alignment: Alignment.center,
                          children: [
                            Icon(Icons.play_circle_fill, color: Colors.white, size: 28),
                            Positioned(
                              bottom: 3,
                              child: Text(
                                "VIDEO",
                                style: TextStyle(color: Colors.white70, fontSize: 8, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      top: -6,
                      right: -6,
                      child: GestureDetector(
                        onTap: () {
                          setState(() {
                            _existingTechnicianVideos.removeAt(idx);
                          });
                        },
                        child: const CircleAvatar(
                          radius: 10,
                          backgroundColor: Colors.red,
                          child: Icon(Icons.close, size: 12, color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildSmallWaveMic(InspectionsummarypageController controller) {
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: Colors.red.withOpacity(0.08),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 30,
            height: 20,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: List.generate(
                3,
                (index) => TweenAnimationBuilder<double>(
                  tween: Tween(begin: 4, end: 12),
                  duration: Duration(milliseconds: 300 + (index * 100)),
                  builder: (_, value, __) {
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: 3,
                      height: controller.isListening ? value : 4,
                      decoration: BoxDecoration(
                        color: Colors.red,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          InkWell(
            onTap: controller.stopListening,
            child: const Icon(Icons.close, size: 14, color: Colors.red),
          ),
        ],
      ),
    );
  }

  bool _isAllChecklistSaved(InspectionFormController formCtrl) {
    if (_reInspectionTaskIds.isNotEmpty) {
      return _reInspectionTaskIds.every((id) => formCtrl.isTaskSaved(id));
    }
    return formCtrl.savedTasks > 0;
  }

  String _getTaskName(
    int taskId,
    InspectionTypeDetailsController detailsCtrl,
    InspectionsummarypageController summaryCtrl,
  ) {
    for (final list in summaryCtrl.groupedItems.values) {
      for (final item in list) {
        if (item.taskId == taskId) {
          return item.title;
        }
      }
    }
    for (final task in detailsCtrl.allTaskComponents) {
      if (task is Map && task["itcId"] == taskId) {
        return task["itcName"]?.toString() ?? "Task #$taskId";
      }
    }
    for (final entry in detailsCtrl.groupedTasks.entries) {
      for (final task in entry.value) {
        final comp = task["components"];
        if (comp is Map && comp["itcId"] == taskId) {
          return comp["itcName"]?.toString() ?? "Task #$taskId";
        }
      }
    }
    return "Task #$taskId";
  }

  Map<String, dynamic>? _getComponentMetadata(
    int taskId,
    InspectionTypeDetailsController detailsCtrl,
    InspectionsummarypageController summaryCtrl,
  ) {
    String? customerComments;
    try {
      for (final items in summaryCtrl.groupedItems.values) {
        for (final item in items) {
          if (item.taskId == taskId) {
            if (item.initialNote.isNotEmpty) {
              customerComments = item.initialNote;
            }
            break;
          }
        }
        if (customerComments != null) break;
      }
    } catch (_) {}

    for (final task in detailsCtrl.allTaskComponents) {
      if (task is Map && task["itcId"] == taskId) {
        return {
          "itcId": task["itcId"],
          "itcName": task["itcName"],
          "categoryId": task["categoryId"] ?? 0,
          "categoryName": task["categoryName"] ?? "Custom Re-Inspection",
          "allowGood": task["allowGood"] ?? true,
          "allowRepair": task["allowRepair"] ?? true,
          "allowReplace": task["allowReplace"] ?? true,
          "allowPoor": task["allowPoor"] ?? true,
          "allowNotApplicable": task["allowNotApplicable"] ?? false,
          "allowPhoto": task["allowPhoto"] ?? true,
          "allowAudio": task["allowAudio"] ?? true,
          "photoMandatory": task["photoMandatory"] ?? false,
          "audioMandatory": task["audioMandatory"] ?? false,
          "instructionText": task["instructionText"],
          "assemblyCodeName": task["assemblyCodeName"],
          "assemblyCodeDesc": task["assemblyCodeDesc"],
          "repairGroupName": task["repairGroupName"],
          "repairGroupDesc": task["repairGroupDesc"],
          "customerComments": customerComments ?? task["customerComments"],
        };
      }
    }
    for (final entry in detailsCtrl.groupedTasks.entries) {
      for (final task in entry.value) {
        final comp = task["components"];
        if (comp is Map && comp["itcId"] == taskId) {
          return {
            "itcId": comp["itcId"],
            "itcName": comp["itcName"],
            "categoryId": entry.key,
            "categoryName":
                task["categoryName"] ?? comp["categoryName"] ?? "General Re-Inspection",
            "allowGood": comp["allowGood"] ?? true,
            "allowRepair": comp["allowRepair"] ?? true,
            "allowReplace": comp["allowReplace"] ?? true,
            "allowPoor": comp["allowPoor"] ?? true,
            "allowNotApplicable": comp["allowNotApplicable"] ?? false,
            "allowPhoto": comp["allowPhoto"] ?? true,
            "allowAudio": comp["allowAudio"] ?? true,
            "photoMandatory": comp["photoMandatory"] ?? false,
            "audioMandatory": comp["audioMandatory"] ?? false,
            "instructionText": comp["instructionText"],
            "assemblyCodeName": comp["assemblyCodeName"],
            "assemblyCodeDesc": comp["assemblyCodeDesc"],
            "repairGroupName": comp["repairGroupName"],
            "repairGroupDesc": comp["repairGroupDesc"],
            "customerComments":
                customerComments ?? comp["customerComments"] ?? task["customerComments"],
          };
        }
      }
    }
    return null;
  }

  void _showPendingChecklistWarning(
    InspectionTypeDetailsController detailsCtrl,
    InspectionFormController formCtrl,
    InspectionsummarypageController summaryCtrl,
  ) {
    final pendingTaskIds = _reInspectionTaskIds
        .where((id) => !formCtrl.isTaskSaved(id))
        .toList();

    if (_reInspectionTaskIds.isNotEmpty && pendingTaskIds.isNotEmpty) {
      final List<String> pendingNames = [];
      for (final id in pendingTaskIds.take(2)) {
        final name = _getTaskName(id, detailsCtrl, summaryCtrl);
        if (name.isNotEmpty) pendingNames.add(name);
      }
      final String pendingSuffix = pendingNames.isNotEmpty
          ? ": ${pendingNames.join(', ')}${pendingTaskIds.length > 2 ? ', ...' : ''}"
          : "";
      CustomToast.showWarning(
        context,
        "Please complete and save all re-inspection checklist items before submitting (${pendingTaskIds.length} pending$pendingSuffix)",
      );
      return;
    }

    if (_reInspectionTaskIds.isEmpty && formCtrl.savedTasks == 0) {
      CustomToast.showWarning(
        context,
        "No re-inspection checklist items completed. Please complete at least one item before submitting.",
      );
      return;
    }
  }

  Future<void> _submitReInspectionReport(
    InspectionTypeDetailsController controller,
    InspectionFormController formController,
    InspectionsummarypageController summaryController,
  ) async {
    FocusScope.of(context).unfocus();
    _commentFocusNode.unfocus();

    if (_isSubmitting) return;
    final pendingTaskIds = _reInspectionTaskIds
        .where((id) => !formController.isTaskSaved(id))
        .toList();

    if (_reInspectionTaskIds.isNotEmpty && pendingTaskIds.isNotEmpty) {
      final List<String> pendingNames = [];
      for (final id in pendingTaskIds.take(2)) {
        final name = _getTaskName(id, controller, summaryController);
        if (name.isNotEmpty) pendingNames.add(name);
      }
      final String pendingSuffix = pendingNames.isNotEmpty
          ? ": ${pendingNames.join(', ')}${pendingTaskIds.length > 2 ? ', ...' : ''}"
          : "";
      FocusScope.of(context).unfocus();
      _commentFocusNode.unfocus();
      CustomToast.showWarning(
        context,
        "Please complete and save all re-inspection checklist items before submitting (${pendingTaskIds.length} pending$pendingSuffix)",
      );
      return;
    }

    if (_reInspectionTaskIds.isEmpty && formController.savedTasks == 0) {
      FocusScope.of(context).unfocus();
      _commentFocusNode.unfocus();
      CustomToast.showWarning(
        context,
        "No re-inspection checklist items completed. Please complete at least one item before submitting.",
      );
      return;
    }

    if (_technicianPhotos.length + _existingTechnicianPhotos.length > 3) {
      FocusScope.of(context).unfocus();
      _commentFocusNode.unfocus();
      CustomToast.showWarning(context, "Maximum 3 images can be uploaded as technician comments");
      return;
    }
    if (_technicianVideos.length + _existingTechnicianVideos.length > 1) {
      FocusScope.of(context).unfocus();
      _commentFocusNode.unfocus();
      CustomToast.showWarning(context, "Maximum 1 video can be uploaded as technician comments");
      return;
    }

    // Explicitly unfocus before opening confirmation dialog
    FocusScope.of(context).unfocus();
    _commentFocusNode.unfocus();

    final confirm = await InspectionReviewConfirmationModal.show(
      context: context,
      jobId: widget.jobId,
      formId: summaryController.vimIfMasterId ?? 0,
      inspectionTypeId: 2,
      isReInspection: true,
      lookupComponent: (taskId) =>
          _getComponentMetadata(taskId, controller, summaryController),
    );

    // Explicitly unfocus again upon modal return to avoid automatic focus restoration
    FocusScope.of(context).unfocus();
    _commentFocusNode.unfocus();

    if (confirm != true) return;

    setState(() {
      _isSubmitting = true;
    });

    FocusScope.of(context).unfocus();
    _commentFocusNode.unfocus();

    try {
      final bool isCustom =
          summaryController.vimIfMasterId == null ||
          summaryController.vimIfMasterId == 0;
      final List<int> visibleTaskIds = [];
      if (isCustom) {
        for (final task in controller.allTaskComponents) {
          final taskId = task["itcId"];
          if (taskId != null) {
            final int idInt = taskId is num ? taskId.toInt() : int.tryParse(taskId.toString()) ?? 0;
            final isReInspectionItem = _reInspectionTaskIds.contains(idInt);
            final isSaved = formController.isTaskSaved(idInt);
            final isNewComponent =
                !_initialCompletedTaskIds.contains(idInt) && isSaved;
            if (_initialCompletedTaskIds.contains(idInt) && !isReInspectionItem) {
              continue;
            }
            if (isReInspectionItem || isNewComponent) {
              visibleTaskIds.add(idInt);
            }
          }
        }
      } else {
        for (final entry in controller.groupedTasks.entries) {
          final rawTasks = entry.value;
          for (final task in rawTasks) {
            final components = task["components"];
            final taskId = components?["itcId"];
            if (taskId != null) {
              final isReInspectionItem = _reInspectionTaskIds.contains(taskId);
              final isSaved = formController.isTaskSaved(taskId);
              final isNewComponent =
                  !_initialCompletedTaskIds.contains(taskId) && isSaved;
              if (isReInspectionItem || isNewComponent) {
                visibleTaskIds.add(taskId);
              }
            }
          }
        }
      }

      int formId = summaryController.vimIfMasterId ?? 0;
      int taskToSaveId = visibleTaskIds.isNotEmpty ? visibleTaskIds.first : 0;

      if (taskToSaveId == 0) {
        if (isCustom) {
          for (final task in controller.allTaskComponents) {
            final taskId = task["itcId"];
            if (taskId != null) {
              final int parsedId = taskId is num ? taskId.toInt() : int.tryParse(taskId.toString()) ?? 0;
              if (parsedId > 0) {
                taskToSaveId = parsedId;
                break;
              }
            }
          }
        } else {
          for (final entry in controller.groupedTasks.entries) {
            final rawTasks = entry.value;
            for (final task in rawTasks) {
              final components = task["components"];
              final taskId = components?["itcId"];
              if (taskId != null) {
                final int parsedId = taskId is num ? taskId.toInt() : int.tryParse(taskId.toString()) ?? 0;
                if (parsedId > 0) {
                  taskToSaveId = parsedId;
                  break;
                }
              }
            }
            if (taskToSaveId > 0) break;
          }
        }
      }

      // Save technician comments and media (photos and videos)
      final tempCardController = InspectioncardController();
      await tempCardController.uploadTechnicianCommentsMedia(
        jobId: widget.jobId,
        inspectionTypeId: 2,
        comments: _commentController.text.trim(),
        images: _technicianPhotos,
        videos: _technicianVideos,
        existingImages: _existingTechnicianPhotos,
        existingVideos: _existingTechnicianVideos,
      );

      if (taskToSaveId > 0) {
        await tempCardController.loadExistingTask(
          formController: formController,
          taskId: taskToSaveId,
          isReInspection: true,
        );

        await tempCardController.saveSingleInspectionTask(
          status: 11,
          jobId: widget.jobId,
          taskId: taskToSaveId,
          formId: formId,
          viReInspection: true,
          vimAdditionalComments: _commentController.text,
          vimInspectionType: 2,
        );
      }

      final success = await controller.changeStatus(
        jobId: widget.jobId,
        status: 12,
      );
      if (!mounted) return;
      if (success) {
        CustomToast.showSuccess(context, "Re-inspection report submitted successfully");
        context.go(
          "/inspectionsummarypage",
          extra: {"jobId": widget.jobId, "flag": 2, "fromSubmission": true},
        );
      } else {
        CustomToast.showError(context, "Failed to submit re-inspection report");
      }
    } catch (e) {
      CustomToast.showError(context, "Unexpected error: $e");
    } finally {
      if (mounted) {
        FocusScope.of(context).unfocus();
        _commentFocusNode.unfocus();
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  Future<void> showTechnicianBottomSheet(
    BuildContext context,
    InspectionDetailsController controller,
  ) async {
    final parentContext = context;
    await controller.getTechnicianList();

    TextEditingController searchController = TextEditingController();
    List<Map<String, dynamic>> filteredList = List.from(
      controller.technicianList,
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 20,
                bottom: MediaQuery.of(context).viewInsets.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 50,
                    height: 5,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade400,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    "Technician List",
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 15),
                  SizedBox(
                    height: 40,
                    child: TextField(
                      controller: searchController,
                      decoration: InputDecoration(
                        hintText: "Search Technician",
                        prefixIcon: const Icon(Icons.search),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onChanged: (value) {
                        setModalState(() {
                          filteredList = controller.technicianList
                              .where(
                                (e) => e["userName"]
                                    .toString()
                                    .toLowerCase()
                                    .contains(value.toLowerCase()),
                              )
                              .toList();
                        });
                      },
                    ),
                  ),
                  const SizedBox(height: 15),
                  SizedBox(
                    height: 400,
                    child: ListView.builder(
                      itemCount: filteredList.length,
                      itemBuilder: (context, index) {
                        final technician = filteredList[index];
                        return Card(
                          elevation: 2,
                          margin: const EdgeInsets.only(bottom: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: Colors.green.shade100,
                              child: const Icon(
                                Icons.person,
                                color: Colors.green,
                              ),
                            ),
                            title: Text(
                              technician["userName"]
                                  .toString()
                                  .split(' ')
                                  .map(
                                    (word) => word.isNotEmpty
                                        ? '${word[0].toUpperCase()}${word.substring(1).toLowerCase()}'
                                        : '',
                                  )
                                  .join(' '),
                            ),
                            subtitle: Text("Active: ${technician["activeJobCardCount"] ?? 0} | Completed: ${technician["completedJobCardCount"] ?? 0}"),
                            trailing: const Icon(
                              Icons.add,
                              size: 16,
                              color: Colors.green,
                            ),
                            onTap: () async {
                              Navigator.pop(context);
                              final success = await controller.assignTechnician(
                                jobId: widget.jobId,
                                assigneeId:
                                    int.tryParse(
                                      technician["userId"].toString(),
                                    ) ??
                                    0,
                                supervisorId: controller.loginTechnicianId ?? 0,
                                technicianName: technician["userName"].toString(),
                                formMasterId: parentContext.read<InspectionsummarypageController>().vimIfMasterId,
                                status: 18,
                              );
                              if (!mounted) return;
                              if (success) {
                                CustomToast.showSuccess(parentContext, "Technician Assigned for Re-Inspection");
                                if (parentContext.read<AuthenticationController>().isAdmin) {
                                  // Admin continues in the workflow: reload so the page
                                  // switches to Re-Inspection Assigned (perform / reassign).
                                  await parentContext
                                      .read<JobcarddetailsController>()
                                      .postJobCardDetails(widget.jobId, forceRefresh: true);
                                  if (!mounted) return;
                                  await loadData();
                                } else {
                                  parentContext.go("/home");
                                }
                              } else {
                                CustomToast.showError(parentContext, "Technician Assignment Failed");
                              }
                            },
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _showGeneralInspectionBottomSheet(
    BuildContext context,
    InspectionTypeDetailsController controller,
  ) {
    final inspectionFormController = Provider.of<InspectionFormController>(
      context,
      listen: false,
    );
    final summaryCtrl = Provider.of<InspectionsummarypageController>(
      context,
      listen: false,
    );
    final int inspectionTypeId = summaryCtrl.vimInspectionTypeId ?? 2;
    FocusManager.instance.primaryFocus?.unfocus();
    final searchController = TextEditingController();
    final parentContext = context;

    showModalBottomSheet(
      context: parentContext,
      requestFocus: false,
      isScrollControlled: true,
      enableDrag: false,
      isDismissible: false,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom + 20,
          ),
          child: MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: inspectionFormController),
              ChangeNotifierProvider.value(value: controller),
            ],
            child:
                Consumer2<
                  InspectionFormController,
                  InspectionTypeDetailsController
                >(
                  builder: (context, formController, detailsController, _) {
                    return DraggableScrollableSheet(
                      expand: false,
                      initialChildSize: 0.95,
                      maxChildSize: 0.95,
                      minChildSize: 0.95,
                      shouldCloseOnMinExtent: false,
                      builder: (context, scrollController) {
                        final pendingTasks = controller.filteredTaskComponents
                            .where((task) {
                              final taskId = task["itcId"];
                              return taskId != null &&
                                  !formController.isTaskSaved(taskId);
                            })
                            .toList();
                        return ListView(
                          controller: scrollController,
                          primary: false,
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.all(12),
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: Container(
                                  width: 30,
                                  height: 30,
                                  decoration: BoxDecoration(
                                    border: Border.all(color: Colors.red),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: InkWell(
                                    onTap: () {
                                      Navigator.pop(parentContext);
                                    },
                                    child: const Icon(
                                      Icons.close,
                                      size: 16,
                                      color: Colors.red,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            SizedBox(
                              height: 40,
                              child: TextField(
                                controller: searchController,
                                onChanged: (value) {
                                  detailsController.searchTaskComponents(value);
                                },
                                decoration: InputDecoration(
                                  hintText: "Search Inspection",
                                  prefixIcon: const Icon(Icons.search),
                                  suffixIcon: detailsController.isSearching
                                      ? const Padding(
                                          padding: EdgeInsets.all(10),
                                          child: SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          ),
                                        )
                                      : null,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            if (controller.filteredTaskComponents.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(20),
                                child: Center(
                                  child: Text("No inspections found"),
                                ),
                              ),

                            if (pendingTasks.isNotEmpty)
                              ...pendingTasks.map((components) {
                                final formId = summaryCtrlMasterId();
                                return ChangeNotifierProvider(
                                  key: ValueKey(components["itcId"]),
                                  create: (_) => InspectioncardController(),
                                  child: InspectionCard(
                                    categoryId:
                                        components["itcCategoryId"] ??
                                        components["categoryId"] ??
                                        0,
                                    jobid: widget.jobId,
                                    taskid: components["itcId"],
                                    formid: formId,
                                    title: components["itcName"] ?? "",
                                    inspectionTaskGoodFlag:
                                        components["allowGood"] ?? false,
                                    inspectionTaskRepairFlag:
                                        components["allowRepair"] ?? false,
                                    inspectionTaskReplaceFlag:
                                        components["allowReplace"] ?? false,
                                    inspectionTaskPoorFlag:
                                        components["allowPoor"] ?? false,
                                    inspectionTaskNotApplicable:
                                        components["allowNotApplicable"] ??
                                        false,
                                    inspectionTaskPhotoFlag:
                                        components["allowPhoto"] ?? false,
                                    inspectionTaskAudioFlag:
                                        components["allowAudio"] ?? false,
                                    inspectionTaskInstruction:
                                        components["instructionText"] ?? "",
                                    inspectionPhotoMandatory:
                                        components["photoMandatory"] ?? false,
                                    inspectionAudioMandatory:
                                        components["audioMandatory"] ?? false,
                                    allowMultipleImage:
                                        components["allowMultipleImage"] ==
                                        true,
                                    allowVideo:
                                        components["allowVideo"] == true,
                                    assemblyCodeName:
                                        components["assemblyCodeName"] ?? "",
                                    assemblyCodeDesc:
                                        components["assemblyCodeDesc"] ?? "",
                                    repairGroupName:
                                        components["repairGroupName"] ?? "",
                                    repairGroupDesc:
                                        components["repairGroupDesc"] ?? "",
                                    inspectionTypeid: inspectionTypeId,
                                    isReInspection: true,
                                    isInBottomSheet: true,
                                  ),
                                );
                              }),
                            const SizedBox(height: 20),
                          ],
                        );
                      },
                    );
                  },
                ),
          ),
        );
      },
    );
  }

  Future<void> showReassignTechnicianBottomSheet(BuildContext context) async {
    final parentContext = context;
    final controller = context.read<InspectionDetailsController>();
    final jobCtrl = context.read<JobcarddetailsController>();
    final currentTechId = int.tryParse(jobCtrl.jobCardData?["jobcard"]?["jobTechnicianId"]?["userId"]?.toString() ?? "") ?? -1;

    await controller.getTechnicianList();

    TextEditingController searchController = TextEditingController();

    List<Map<String, dynamic>> filteredList = List.from(
      controller.technicianList,
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 20,
                bottom: MediaQuery.of(context).viewInsets.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 50,
                    height: 5,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade400,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    "Reassign Technician",
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    "Current: ${jobCtrl.assignedTechnicianName ?? 'None'}",
                    style: const TextStyle(fontSize: 14, color: Colors.grey, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 15),
                  SizedBox(
                    height: 40,
                    child: TextField(
                      controller: searchController,
                      decoration: InputDecoration(
                        hintText: "Search Technician",
                        prefixIcon: const Icon(Icons.search),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onChanged: (value) {
                        setModalState(() {
                          filteredList = controller.technicianList
                              .where(
                                (e) => e["userName"]
                                    .toString()
                                    .toLowerCase()
                                    .contains(value.toLowerCase()),
                              )
                              .toList();
                        });
                      },
                    ),
                  ),
                  const SizedBox(height: 15),
                  SizedBox(
                    height: 300,
                    child: ListView.builder(
                      itemCount: filteredList.length,
                      itemBuilder: (context, index) {
                        final technician = filteredList[index];
                        final isCurrentTech = int.tryParse(technician["userId"].toString()) == currentTechId;
                        return Card(
                          elevation: 2,
                          margin: const EdgeInsets.only(bottom: 10),
                          color: isCurrentTech ? Colors.green.shade50 : null,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: isCurrentTech ? Colors.green.shade100 : Colors.blue.shade100,
                              child: Icon(
                                Icons.person,
                                color: isCurrentTech ? Colors.green : Colors.blue,
                              ),
                            ),
                            title: Text(
                              technician["userName"]
                                  .toString()
                                  .split(' ')
                                  .map(
                                    (word) => word.isNotEmpty
                                        ? '${word[0].toUpperCase()}${word.substring(1).toLowerCase()}'
                                        : '',
                                  )
                                  .join(' '),
                            ),
                            subtitle: Text(
                              isCurrentTech 
                                  ? "Current Technician" 
                                  : "Active: ${technician["activeJobCardCount"] ?? 0} | Completed: ${technician["completedJobCardCount"] ?? 0}",
                              style: TextStyle(
                                color: isCurrentTech ? Colors.green.shade700 : Colors.grey.shade600,
                                fontWeight: isCurrentTech ? FontWeight.bold : FontWeight.normal,
                              ),
                            ),
                            trailing: isCurrentTech
                                ? const Icon(
                                    Icons.check_circle,
                                    size: 20,
                                    color: Colors.green,
                                  )
                                : const Icon(
                                    Icons.sync_alt,
                                    size: 16,
                                    color: Colors.blue,
                                  ),
                            onTap: isCurrentTech ? null : () async {
                              final confirm = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: const Text("Confirm Reassignment"),
                                  content: Text("Are you sure you want to reassign this job card to ${technician["userName"]}?"),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(ctx, false),
                                      child: const Text("CANCEL"),
                                    ),
                                    ElevatedButton(
                                      onPressed: () => Navigator.pop(ctx, true),
                                      child: const Text("REASSIGN"),
                                    ),
                                  ],
                                ),
                              );

                              if (confirm == true) {
                                Navigator.pop(context); // close bottom sheet
                                final res = await controller.reassignTechnician(
                                  jobId: widget.jobId,
                                  newTechnicianId: int.tryParse(technician["userId"].toString()) ?? 0,
                                  reassignedById: controller.loginTechnicianId ?? 0,
                                  technicianName: technician["userName"].toString(),
                                );
                                if (res["success"] == true) {
                                  CustomToast.showSuccess(parentContext, res["message"] ?? "Technician Reassigned Successfully");
                                } else {
                                  CustomToast.showError(parentContext, res["message"] ?? "Technician Reassignment Failed");
                                }
                                parentContext.read<JobcarddetailsController>().postJobCardDetails(widget.jobId, forceRefresh: true);
                              }
                            },
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
