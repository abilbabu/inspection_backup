import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:inspection/utils/custom_toast.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inspection/controller/inspectionCard_controller.dart';
import 'package:inspection/controller/inspectionFormController.dart';
import 'package:inspection/controller/inspectionTypeDetails_controller.dart';
import 'package:inspection/controller/jobCardDetails_controller.dart';
import 'package:inspection/utils/constant/appTextStyle_constants.dart';
import 'package:inspection/utils/constant/color_constants.dart';
import 'package:inspection/view/global_widgets/cameraCaptureScreen.dart';
import 'package:inspection/view/global_widgets/customAppBar.dart';
import 'package:inspection/view/global_widgets/customButtonWidget.dart';
import 'package:inspection/view/global_widgets/fullScreenImage.dart';
import 'package:inspection/view/global_widgets/previous_inspection_history_modal.dart';
import 'package:inspection/view/global_widgets/vehicleSummaryWidget.dart';
import 'package:inspection/view/inspection_screen/widgets/inspection_card.dart';
import 'package:inspection/view/inspection_screen/widgets/confirm_submission_dialog.dart';
import 'package:inspection/view/inspection_screen/widgets/inspection_review_confirmation_modal.dart';
import 'package:inspection/view/inspection_screen/widgets/fullscreen_image_screen.dart';
import 'package:inspection/view/inspection_screen/widgets/inspection_fullscreenvideo.dart';
import 'package:provider/provider.dart';
import 'package:shimmer_animation/shimmer_animation.dart';

class InspectionTypeDetailspage extends StatefulWidget {
  final int inspectionFormId;
  final int jobId;
  final int? inspectionTypeId;
  const InspectionTypeDetailspage({
    super.key,
    required this.inspectionFormId,
    required this.jobId,
    this.inspectionTypeId,
  });

  @override
  State<InspectionTypeDetailspage> createState() =>
      _InspectionTypeDetailspageState();
}

class _InspectionTypeDetailspageState extends State<InspectionTypeDetailspage> {
  final TextEditingController _commentController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _commentFocusNode = FocusNode();
  final Set<int> _reInspectionTaskIds = {};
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

      final prefs = await SharedPreferences.getInstance();
      final deptVal = prefs.get("userDepartment");
      final deptId = int.tryParse(deptVal?.toString() ?? "0") ?? 0;
      if (deptId == 2 || deptId == 5) {
        if (mounted) {
          CustomToast.showError(context, "Access Denied: Supervisors and Job Controllers cannot access inspection details.");
          if (context.canPop()) {
            context.pop();
          } else {
            context.go("/home");
          }
        }
        return;
      }

      final detailsController = context.read<InspectionTypeDetailsController>();
      final formController = context.read<InspectionFormController>();

      if (widget.inspectionTypeId == 2) {
        detailsController.getComponentList();
      }

      final inspectionResponse = await detailsController.loadPage(
        jobId: widget.jobId,
        inspectionFormId: widget.inspectionFormId,
        formController: formController,
      );

      if (inspectionResponse != null &&
          inspectionResponse.success == true &&
          inspectionResponse.data != null) {
        final data = inspectionResponse.data as Map<String, dynamic>;
        final inspections = (data["inspections"] as List?) ?? [];

        Map<String, dynamic>? matchingInspection;
        final bool isCustom =
            widget.inspectionTypeId == 2 || widget.inspectionFormId == 0;

        for (final item in inspections) {
          if (item is! Map) continue;
          final master = item["master"];
          final rawFormId = item["inspectionFormId"] ??
              (master is Map ? master["vimIfMasterId"] : null);
          final int parsedFormId = rawFormId is num
              ? rawFormId.toInt()
              : (int.tryParse(rawFormId?.toString() ?? "") ?? 0);
          final rawType = master is Map ? master["vimInspectionType"] : null;
          final int parsedType = rawType is num
              ? rawType.toInt()
              : (int.tryParse(rawType?.toString() ?? "") ?? 0);

          if (isCustom) {
            // Match custom inspection (formId 0, initial custom run is not re-inspection type 2, and not basic inspection type 0)
            if (parsedFormId == 0 && parsedType != 2 && parsedType != 0) {
              matchingInspection = Map<String, dynamic>.from(item);
              break;
            }
          } else {
            // Match predefined inspection by formId (exclude basic inspection type 0)
            if (parsedFormId == widget.inspectionFormId && parsedType != 0) {
              matchingInspection = Map<String, dynamic>.from(item);
              break;
            }
          }
        }

        // Fallback for custom inspection if only 1 custom inspection exists
        if (matchingInspection == null && isCustom) {
          for (final item in inspections) {
            if (item is! Map) continue;
            final master = item["master"];
            final rawFormId = item["inspectionFormId"] ??
                (master is Map ? master["vimIfMasterId"] : null);
            final int parsedFormId = rawFormId is num
                ? rawFormId.toInt()
                : (int.tryParse(rawFormId?.toString() ?? "") ?? 0);
            final rawType = master is Map ? master["vimInspectionType"] : null;
            final int parsedType = rawType is num
                ? rawType.toInt()
                : (int.tryParse(rawType?.toString() ?? "") ?? 0);
            if (parsedFormId == 0 && parsedType != 0 && parsedType != 2) {
              matchingInspection = Map<String, dynamic>.from(item);
              break;
            }
          }
        }

        if (matchingInspection != null) {
          final master = matchingInspection["master"];
          if (master is Map) {
            final comment =
                master["vimAdditionalComments"]?.toString().trim() ?? "";
            if (comment.isNotEmpty && comment.toLowerCase() != "null") {
              _commentController.text = comment;
            } else {
              _commentController.clear();
            }

            if (master["vimTechnicianImages"] != null) {
              final raw = master["vimTechnicianImages"].toString();
              if (raw.trim().isNotEmpty && raw.toLowerCase() != "null") {
                _existingTechnicianPhotos = raw
                    .split(',')
                    .map((s) => s.trim())
                    .where((s) => s.isNotEmpty && s.toLowerCase() != "null")
                    .toList();
              } else {
                _existingTechnicianPhotos = [];
              }
            } else {
              _existingTechnicianPhotos = [];
            }

            if (master["vimTechnicianVideos"] != null) {
              final raw = master["vimTechnicianVideos"].toString();
              if (raw.trim().isNotEmpty && raw.toLowerCase() != "null") {
                _existingTechnicianVideos = raw
                    .split(',')
                    .map((s) => s.trim())
                    .where((s) => s.isNotEmpty && s.toLowerCase() != "null")
                    .toList();
              } else {
                _existingTechnicianVideos = [];
              }
            } else {
              _existingTechnicianVideos = [];
            }
          } else {
            _commentController.clear();
            _existingTechnicianPhotos = [];
            _existingTechnicianVideos = [];
          }

          final completedTasks =
              (matchingInspection["completedTasks"] as List?) ?? [];
          if (!mounted) return;
          setState(() {
            _reInspectionTaskIds.clear();
            for (final savedTask in completedTasks) {
              if (savedTask is! Map) continue;
              final val = savedTask["viReInspection"];
              final isRe = val == true ||
                  val == 1 ||
                  val?.toString() == "true" ||
                  val?.toString() == "1";
              if (isRe) {
                final rawId = savedTask["viTaskId"];
                final int? taskId = rawId is num
                    ? rawId.toInt()
                    : int.tryParse(rawId?.toString() ?? "");
                if (taskId != null) {
                  _reInspectionTaskIds.add(taskId);
                }
              }
            }
          });
        } else {
          // No saved inspection found for this form/type: start fresh
          _commentController.clear();
          _existingTechnicianPhotos = [];
          _existingTechnicianVideos = [];
          if (mounted) {
            setState(() {
              _reInspectionTaskIds.clear();
            });
          }
        }
      }
    });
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
    return PopScope(
      canPop: _canPop,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        _handleBackNavigation();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: CustomAppBar(
          title: 'Inspection Details',
          onBackPress: () {
            _handleBackNavigation();
          },
        ),
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Consumer<InspectionTypeDetailsController>(
            builder: (context, controller, _) {
              if (controller.isLoading) {
                return ListView(
                  children: List.generate(4, (_) => _inspectionShimmer()),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(height: 16),
                  VehicleSummaryWidget(jobId: widget.jobId),
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Text(
                            controller.inspectionFormName.toUpperCase(),
                            style: ApptextstyleConstants.boldText(
                              color: ColorConstants.textBlueColor,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: () {
                            final jobCtrl =
                                context.read<JobcarddetailsController>();
                            final jobcard = jobCtrl.jobCardData?["jobcard"];
                            final customer = jobcard?["customer"];
                            showPreviousInspectionHistoryModal(
                              context,
                              jobId: widget.jobId,
                              customerId: int.tryParse(
                                (customer?["custId"] ?? customer?["cust_id"])
                                        ?.toString() ??
                                    "",
                              ),
                              customerMobile:
                                  (customer?["custMobile"] ??
                                          customer?["cust_mobile"])
                                      ?.toString(),
                              customerName:
                                  (customer?["custName"] ??
                                          customer?["cust_name"])
                                      ?.toString(),
                            );
                          },
                          borderRadius: BorderRadius.circular(20),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  ColorConstants.textBlueColor.withOpacity(0.08),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: ColorConstants.textBlueColor
                                    .withOpacity(0.4),
                                width: 0.9,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: const [
                                Icon(
                                  Icons.history_rounded,
                                  size: 15,
                                  color: ColorConstants.textBlueColor,
                                ),
                                SizedBox(width: 4),
                                Text(
                                  "Inspection History",
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: ColorConstants.textBlueColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (widget.inspectionTypeId == 2) ...[
                    Consumer<InspectionFormController>(
                      builder: (context, formController, _) {
                        final completedTasks = controller.allTaskComponents
                            .where((task) {
                              final taskId = task["itcId"];
                              return taskId != null &&
                                  formController.isTaskSaved(taskId);
                            })
                            .toList();
                        return Flexible(
                          child: SingleChildScrollView(
                            child: Column(
                              children: [
                                if (completedTasks.isNotEmpty)
                                  Container(
                                    margin: const EdgeInsets.only(bottom: 10),
                                    decoration: BoxDecoration(
                                      border: Border.all(color: Colors.green),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: ExpansionTile(
                                      initiallyExpanded: false,
                                      iconColor: Colors.green,
                                      collapsedIconColor: Colors.green,
                                      title: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              "Completed Inspections",
                                              style:
                                                  ApptextstyleConstants.lightText(
                                                    color: ColorConstants
                                                        .greenColor,
                                                    fontSize: 16,
                                                  ),
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: Colors.green.withOpacity(
                                                0.12,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(20),
                                              border: Border.all(
                                                color: Colors.green,
                                              ),
                                            ),
                                            child: Text(
                                              completedTasks.length.toString(),
                                              style: const TextStyle(
                                                color: Colors.green,
                                                fontSize: 15,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      children: completedTasks.map((
                                        components,
                                      ) {
                                        return ChangeNotifierProvider(
                                          key: ValueKey(components["itcId"]),
                                          create: (_) =>
                                              InspectioncardController(),
                                          child: InspectionCard(
                                            jobid: widget.jobId,
                                            taskid: components["itcId"],
                                            formid: widget.inspectionFormId,
                                            title: components["itcName"] ?? "",

                                            inspectionTaskGoodFlag:
                                                components["allowGood"] ??
                                                false,
                                            inspectionTaskRepairFlag:
                                                components["allowRepair"] ??
                                                false,
                                            inspectionTaskReplaceFlag:
                                                components["allowReplace"] ??
                                                false,
                                            inspectionTaskPoorFlag:
                                                components["allowPoor"] ??
                                                false,
                                            inspectionTaskNotApplicable:
                                                components["allowNotApplicable"] ??
                                                false,
                                            inspectionTaskPhotoFlag:
                                                components["allowPhoto"] ??
                                                false,
                                            inspectionTaskAudioFlag:
                                                components["allowAudio"] ??
                                                false,
                                            inspectionTaskInstruction:
                                                components["instructionText"] ??
                                                "",
                                            inspectionPhotoMandatory:
                                                components["photoMandatory"] ??
                                                false,
                                            inspectionAudioMandatory:
                                                components["audioMandatory"] ??
                                                false,
                                            allowMultipleImage:
                                                components["allowMultipleImage"] ==
                                                true,
                                            allowVideo:
                                                components["allowVideo"] ==
                                                true,
                                            assemblyCodeName:
                                                components["assemblyCodeName"] ??
                                                "",
                                            assemblyCodeDesc:
                                                components["assemblyCodeDesc"] ??
                                                "",
                                            repairGroupName:
                                                components["repairGroupName"] ??
                                                "",
                                            repairGroupDesc:
                                                components["repairGroupDesc"] ??
                                                "",
                                            inspectionTypeid:
                                                widget.inspectionTypeId,
                                          ),
                                        );
                                      }).toList(),
                                    ),
                                  ),
                                CustomButtonTwo(
                                  text: "+ CUSTOM INSPECTIONS",
                                  onPressed: () {
                                    controller.getComponentList();
                                    _showGeneralInspectionBottomSheet(
                                      context,
                                      controller,
                                    );
                                  },
                                ),
                                 const SizedBox(height: 10),
                                 _buildBottomSection(
                                   context,
                                   formController,
                                   controller,
                                 ),
                                 const SizedBox(height: 40),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                  SizedBox(height: 10),
                  if (widget.inspectionTypeId != 2) ...[
                    SizedBox(
                      height: 44,
                      child: TextField(
                        controller: _searchController,
                        onChanged: (value) {
                          controller.searchAssignedComponents(
                            widget.inspectionFormId,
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
                          suffixIcon: controller.isSearchingAssigned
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
                                        controller.searchAssignedComponents(
                                          widget.inspectionFormId,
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
                    Consumer<InspectionFormController>(
                      builder: (context, formController, _) {
                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: ColorConstants.activecolor,
                            ),
                            borderRadius: BorderRadius.circular(10),
                            color: Colors.white,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "${formController.savedTasks} / ${formController.totalTasks} completed",
                                style: ApptextstyleConstants.lightText(
                                  color: ColorConstants.blackColor,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 8),
                              TweenAnimationBuilder<double>(
                                tween: Tween<double>(
                                  begin: 0,
                                  end: formController.progress,
                                ),
                                duration: const Duration(milliseconds: 400),
                                curve: Curves.easeInOut,
                                builder: (context, value, _) {
                                  return LinearProgressIndicator(
                                    value: value,
                                    minHeight: 6,
                                    backgroundColor: Colors.grey.shade300,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      ColorConstants.syanColor,
                                    ),
                                    borderRadius: BorderRadius.circular(10),
                                  );
                                },
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                  SizedBox(height: 12),
                  if (widget.inspectionTypeId != 2) ...[
                    Expanded(
                      child: Consumer<InspectionFormController>(
                        builder: (context, formController, _) {
                          final validEntries = controller.groupedTasks.entries
                              .where((e) => e.value.isNotEmpty)
                              .toList();
                          if (validEntries.isEmpty) {
                            return Center(
                              child: Padding(
                                padding: const EdgeInsets.only(top: 40),
                                child: Text(
                                  _searchController.text.isNotEmpty
                                      ? "No items found"
                                      : "No inspection tasks available",
                                  style: TextStyle(
                                    color: Colors.grey.shade600,
                                    fontSize: 16,
                                    fontStyle: FontStyle.italic,
                                  ),
                                ),
                              ),
                            );
                          }
                          return Padding(
                            padding: EdgeInsets.only(
                              bottom:
                                  MediaQuery.of(context).viewInsets.bottom + 20,
                            ),
                            child: ListView.separated(
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 6),
                              itemCount: validEntries.length + 2,
                              itemBuilder: (context, index) {
                                if (index == 0) {
                                  return _buildCombinedInspectionCard(
                                    context,
                                    formController,
                                    controller,
                                  );
                                }
                                if (index == validEntries.length + 1) {
                                  return _buildBottomSection(
                                    context,
                                    formController,
                                    controller,
                                  );
                                }
                                final entry = validEntries[index - 1];
                                final categoryId = entry.key;
                                final rawTasks = entry.value;
                                final pendingTasks = rawTasks.where((task) {
                                  final taskId = task["components"]?["itcId"];
                                  return taskId != null &&
                                      !formController.isTaskSaved(taskId);
                                }).toList();
                                final categoryName =
                                    rawTasks.first["categoryName"] ??
                                    "Category $categoryId";

                                if (pendingTasks.isEmpty) {
                                  return const SizedBox.shrink();
                                }

                                return Container(
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                      color: ColorConstants.activecolor,
                                    ),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    child: ExpansionTile(
                                      initiallyExpanded: true,
                                      iconColor: ColorConstants.blackColor,
                                      collapsedIconColor: Colors.black54,
                                      title: Text(
                                        categoryName,
                                        style: ApptextstyleConstants.lightText(
                                          color: ColorConstants.blackColor,
                                          fontSize: 14,
                                        ),
                                      ),
                                      children: pendingTasks.map((task) {
                                        final components = task["components"];
                                        return ChangeNotifierProvider(
                                          key: ValueKey(components["itcId"]),
                                          create: (_) =>
                                              InspectioncardController(),
                                          child: InspectionCard(
                                            categoryId: categoryId,
                                            jobid: widget.jobId,
                                            taskid: components["itcId"],
                                            formid: widget.inspectionFormId,
                                            title: components["itcName"],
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
                                                components["instructionText"],
                                            inspectionPhotoMandatory:
                                                components["photoMandatory"] ??
                                                false,
                                            inspectionAudioMandatory:
                                                components["audioMandatory"] ??
                                                false,
                                            allowMultipleImage:
                                                components["allowMultipleImage"] ==
                                                true,
                                            allowVideo:
                                                components["allowVideo"] == true,
                                            assemblyCodeName:
                                                components["assemblyCodeName"]
                                                    ?.toString() ??
                                                "",
                                            assemblyCodeDesc:
                                                components["assemblyCodeDesc"]
                                                    ?.toString() ??
                                                "",
                                            repairGroupName:
                                                components["repairGroupName"]
                                                    ?.toString() ??
                                                "",
                                            repairGroupDesc:
                                                components["repairGroupDesc"]
                                                    ?.toString() ??
                                                "",
                                          ),
                                        );
                                      }).toList(),
                                    ),
                                  ),
                                );
                              },
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                  SizedBox(height: 12),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildCombinedInspectionCard(
    BuildContext context,
    InspectionFormController formController,
    InspectionTypeDetailsController controller,
  ) {
    final entries = controller.groupedTasks.entries
        .where((e) => e.value.isNotEmpty)
        .toList();

    if (entries.isEmpty) return const SizedBox.shrink();

    final List<Map<String, dynamic>> allCompletedTasksWithCategory = [];
    for (final entry in entries) {
      final categoryId = entry.key;
      final rawTasks = entry.value;
      for (final task in rawTasks) {
        final taskId = task["components"]?["itcId"];
        if (taskId != null && formController.isTaskSaved(taskId)) {
          allCompletedTasksWithCategory.add({
            "categoryId": categoryId,
            "task": task,
          });
        }
      }
    }

    if (allCompletedTasksWithCategory.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.green),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: ExpansionTile(
          initiallyExpanded: false,
          iconColor: Colors.green,
          collapsedIconColor: Colors.green,
          title: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  "Completed Inspections",
                  style: ApptextstyleConstants.lightText(
                    color: ColorConstants.greenColor,
                    fontSize: 14,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: Colors.green.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Colors.green),
                ),
                child: Text(
                  allCompletedTasksWithCategory.length.toString(),
                  style: const TextStyle(
                    color: Colors.green,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
          children: allCompletedTasksWithCategory.map((item) {
            final categoryId = item["categoryId"];
            final task = item["task"];
            final components = task["components"];
            return ChangeNotifierProvider(
              key: ValueKey(components["itcId"]),
              create: (_) => InspectioncardController(),
              child: InspectionCard(
                categoryId: categoryId,
                jobid: widget.jobId,
                taskid: components["itcId"],
                formid: widget.inspectionFormId,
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
                inspectionPhotoMandatory:
                    components["photoMandatory"] ?? false,
                inspectionAudioMandatory:
                    components["audioMandatory"] ?? false,
                allowMultipleImage:
                    components["allowMultipleImage"] == true,
                allowVideo: components["allowVideo"] == true,
                assemblyCodeName:
                    components["assemblyCodeName"]?.toString() ?? "",
                assemblyCodeDesc:
                    components["assemblyCodeDesc"]?.toString() ?? "",
                repairGroupName:
                    components["repairGroupName"]?.toString() ?? "",
                repairGroupDesc:
                    components["repairGroupDesc"]?.toString() ?? "",
              ),
            );
          }).toList(),
        ),
      ),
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
    FocusManager.instance.primaryFocus?.unfocus();
    final searchController = TextEditingController();
    final parentContext = context;

    showModalBottomSheet(
      context: parentContext,
      requestFocus: false,

      isScrollControlled: true,
      enableDrag: false, // Prevent dragging down to close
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
              ChangeNotifierProvider.value(value: controller), // 👈 ADD THIS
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
                        final completedTasks = controller.filteredTaskComponents
                            .where((task) {
                              final taskId = task["itcId"];
                              return taskId != null &&
                                  formController.isTaskSaved(taskId);
                            })
                            .toList();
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
                            // const SizedBox(height: 10),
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
                            if (completedTasks.isNotEmpty)
                              Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                decoration: BoxDecoration(
                                  border: Border.all(color: Colors.green),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: ExpansionTile(
                                  initiallyExpanded: false,
                                  iconColor: Colors.green,
                                  collapsedIconColor: Colors.green,
                                  title: Row(
                                    children: [
                                      const Expanded(
                                        child: Text("Completed Inspections"),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.green.withOpacity(0.12),
                                          borderRadius: BorderRadius.circular(
                                            20,
                                          ),
                                          border: Border.all(
                                            color: Colors.green,
                                          ),
                                        ),
                                        child: Text(
                                          completedTasks.length.toString(),
                                          style: const TextStyle(
                                            color: Colors.green,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  children: completedTasks.map((components) {
                                    return ChangeNotifierProvider(
                                      key: ValueKey(components["itcId"]),
                                      create: (_) => InspectioncardController(),
                                      child: InspectionCard(
                                        jobid: widget.jobId,
                                        taskid: components["itcId"],
                                        formid: widget.inspectionFormId,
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
                                            components["photoMandatory"] ??
                                            false,
                                        inspectionAudioMandatory:
                                            components["audioMandatory"] ??
                                            false,
                                        allowMultipleImage:
                                            components["allowMultipleImage"] ==
                                            true,
                                        allowVideo:
                                            components["allowVideo"] == true,
                                        assemblyCodeName:
                                            components["assemblyCodeName"] ??
                                            "",
                                        assemblyCodeDesc:
                                            components["assemblyCodeDesc"] ??
                                            "",
                                        repairGroupName:
                                            components["repairGroupName"] ?? "",
                                        repairGroupDesc:
                                            components["repairGroupDesc"] ?? "",
                                        inspectionTypeid:
                                            widget.inspectionTypeId,
                                        isInBottomSheet: true,
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ),
                            if (pendingTasks.isNotEmpty)
                              ...pendingTasks.map((components) {
                                return ChangeNotifierProvider(
                                  key: ValueKey(components["itcId"]),
                                  create: (_) => InspectioncardController(),
                                  child: InspectionCard(
                                    jobid: widget.jobId,
                                    taskid: components["itcId"],
                                    formid: widget.inspectionFormId,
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
                                    inspectionTypeid: widget.inspectionTypeId,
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

  Widget _buildBottomSection(
    BuildContext context,
    InspectionFormController formController,
    InspectionTypeDetailsController controller,
  ) {
    final reInspectionItems = formController.orderedTasks.where((task) {
      return formController.isTaskSaved(task.taskId) &&
          (task.condition == "Replace" ||
              task.condition == "Repair" ||
              task.condition == "Poor");
    }).toList();

    reInspectionItems.sort((a, b) {
      int getWeight(String? cond) {
        if (cond == "Replace") return 0;
        if (cond == "Repair") return 1;
        if (cond == "Poor") return 2;
        return 3;
      }

      return getWeight(a.condition).compareTo(getWeight(b.condition));
    });

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12.0),
      child: Card(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Colors.black12),
        ),
        elevation: 2,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    "Technician Comments",
                    style: ApptextstyleConstants.mediumText(
                      color: ColorConstants.textBlueColor,
                      fontSize: 14,
                    ),
                  ),
                  if (_reInspectionTaskIds.isNotEmpty)
                    const Text(
                      " *",
                      style: TextStyle(color: Colors.red, fontSize: 14),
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
              const SizedBox(height: 8),
              Consumer<InspectionTypeDetailsController>(
                builder: (context, controller, child) {
                  return Stack(
                    alignment: Alignment.topRight,
                    children: [
                      TextField(
                        controller: _commentController,
                        focusNode: _commentFocusNode,
                        enabled: !_isSubmitting,
                        maxLines: 3,
                        decoration: InputDecoration(
                          hintText: "Enter inspection comments...",
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          contentPadding: const EdgeInsets.fromLTRB(
                            12,
                            12,
                            50, // Space for mic
                            12,
                          ),
                        ),
                      ),

                      Positioned(
                        top: 6,
                        right: 6,
                        child: controller.isListening
                            ? _buildSmallWaveMic(controller)
                            : IconButton(
                                icon: const Icon(
                                  Icons.mic_none,
                                  color: Colors.green,
                                ),
                                onPressed: _isSubmitting
                                    ? null
                                    : () async {
                                        await controller.startListening(
                                          controller: _commentController,
                                          context: context,
                                        );
                                      },
                              ),
                      ),
                    ],
                  );
                },
              ),
              _buildTechnicianMediaPreviewStrip(),
              if (reInspectionItems.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  "Needs Re-Inspection Checklist",
                  style: ApptextstyleConstants.mediumText(
                    color: ColorConstants.textBlueColor,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 8),
                Table(
                  columnWidths: const {
                    0: FlexColumnWidth(3),
                    1: FlexColumnWidth(1.2),
                    2: FlexColumnWidth(1.2),
                  },
                  border: TableBorder.all(
                    color: Colors.grey.shade300,
                    width: 1,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  children: [
                    TableRow(
                      decoration: BoxDecoration(color: Colors.grey.shade100),
                      children: const [
                        Padding(
                          padding: EdgeInsets.all(8.0),
                          child: Text(
                            "Component",
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.all(8.0),
                          child: Text(
                            "Status",
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.all(8.0),
                          child: Text(
                            "Re-Insp",
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                    ...reInspectionItems.map((task) {
                      final componentName = _getComponentName(
                        task.taskId,
                        controller,
                      );
                      final isChecked = _reInspectionTaskIds.contains(
                        task.taskId,
                      );
                      return TableRow(
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(
                              componentName,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(
                              task.condition ?? "",
                              style: TextStyle(
                                color: task.condition == "Replace"
                                    ? Colors.red
                                    : task.condition == "Repair"
                                    ? Colors.orange
                                    : Colors.blue,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          Checkbox(
                            value: isChecked,
                            onChanged: (val) {
                              setState(() {
                                if (val == true) {
                                  _reInspectionTaskIds.add(task.taskId);
                                } else {
                                  _reInspectionTaskIds.remove(task.taskId);
                                }
                              });
                            },
                          ),
                        ],
                      );
                    }),
                  ],
                ),
              ],
              const SizedBox(height: 20),
              CustomButtonWidget(
                text: _isSubmitting
                    ? "Please wait..."
                    : "SUBMIT INSPECTION REPORT",
                textSize: 16,
                textColor: Colors.white,
                isDisabled: _isSubmitting ||
                    (widget.inspectionTypeId == 2
                        ? formController.savedTasks == 0
                        : false),
                showLoader: _isSubmitting,
                onPressed: (_isSubmitting ||
                        (widget.inspectionTypeId == 2
                            ? formController.savedTasks == 0
                            : false))
                    ? null
                    : () async {
                        // Immediately unfocus to dismiss keyboard and remove focus from comments
                        FocusScope.of(context).unfocus();
                        _commentFocusNode.unfocus();

                        if (_isSubmitting) return;
                        if (widget.inspectionTypeId != 2) {
                          if (formController.savedTasks < formController.totalTasks ||
                              formController.savedTasks == 0) {
                            FocusScope.of(context).unfocus();
                            _commentFocusNode.unfocus();
                            CustomToast.showWarning(
                              context,
                              "No task inspections completed",
                            );
                            return;
                          }
                        }
                        if (_reInspectionTaskIds.isNotEmpty &&
                            _commentController.text.trim().isEmpty) {
                          FocusScope.of(context).unfocus();
                          _commentFocusNode.unfocus();
                          CustomToast.showWarning(context, "Technician Comments are mandatory when re-inspection items are selected.");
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

                        final confirm =
                            await InspectionReviewConfirmationModal.show(
                          context: context,
                          jobId: widget.jobId,
                          formId: widget.inspectionFormId,
                          inspectionTypeId: widget.inspectionTypeId ?? 1,
                          isReInspection: false,
                          lookupComponent: (taskId) =>
                              _getComponentMetadata(taskId, controller),
                        );

                        // Explicitly unfocus again upon modal return to avoid automatic focus restoration
                        FocusScope.of(context).unfocus();
                        _commentFocusNode.unfocus();

                        if (confirm != true) return;
                        setState(() {
                          _isSubmitting = true;
                        });

                        // Ensure focus remains cleared when submit button is disabled
                        FocusScope.of(context).unfocus();
                        _commentFocusNode.unfocus();

                        try {
                          final itemsToSave = reInspectionItems.isNotEmpty
                              ? reInspectionItems
                              : (formController.orderedTasks.isNotEmpty
                                    ? [formController.orderedTasks.first]
                                    : []);

                          // Save technician comments and media (photos and videos)
                          final tempCardController = InspectioncardController();
                          await tempCardController.uploadTechnicianCommentsMedia(
                            jobId: widget.jobId,
                            inspectionTypeId: widget.inspectionTypeId ?? 1,
                            comments: _commentController.text.trim(),
                            images: _technicianPhotos,
                            videos: _technicianVideos,
                            existingImages: _existingTechnicianPhotos,
                            existingVideos: _existingTechnicianVideos,
                          );

                          for (final task in itemsToSave) {
                            final isChecked = _reInspectionTaskIds.contains(
                              task.taskId,
                            );
                            tempCardController.setSelectedOption(
                              task.condition ?? "Good",
                            );
                            tempCardController.noteController.text = task.note;
                            tempCardController.descriptionController.text =
                                task.description;
                            await tempCardController.saveSingleInspectionTask(
                              status: 5,
                              jobId: widget.jobId,
                              taskId: task.taskId,
                              formId: widget.inspectionFormId,
                              viReInspection: isChecked,
                              vimAdditionalComments: _commentController.text,
                              vimInspectionType: widget.inspectionTypeId ?? 1,
                            );
                          }

                          final targetStatus = _reInspectionTaskIds.isNotEmpty
                              ? 14
                              : 6;

                          final success = await controller.changeStatus(
                            jobId: widget.jobId,
                            status: targetStatus,
                          );
                          if (!mounted) return;
                          if (success) {
                            CustomToast.showSuccess(context, widget.inspectionTypeId == 2 ? "Custom inspection complete" : "Inspection report submitted successfully");
                            final isCustom = widget.inspectionFormId == 0;
                            context.go(
                              "/inspectionsummarypage",
                              extra: {
                                "jobId": widget.jobId,
                                "flag": (isCustom || widget.inspectionTypeId != 2) ? 0 : 2,
                                "fromSubmission": true,
                              },
                            );
                          } else {
                            CustomToast.showError(context, "Failed to submit inspection report");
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
                      },
                    ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTechnicianMediaPreviewStrip() {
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

  String _getComponentName(
    int taskId,
    InspectionTypeDetailsController controller,
  ) {
    for (final categoryTasks in controller.groupedTasks.values) {
      for (final task in categoryTasks) {
        final comp = task["components"];
        if (comp != null && comp["itcId"] == taskId) {
          final compName = comp["itcName"] ?? "Unknown";
          final categoryName = task["categoryName"] ?? "";
          if (categoryName.isNotEmpty) {
            return "$compName ($categoryName)";
          }
          return compName;
        }
      }
    }
    for (final comp in controller.allTaskComponents) {
      if (comp != null && comp["itcId"] == taskId) {
        return comp["itcName"] ?? "Unknown";
      }
    }
    return "Task $taskId";
  }

  Map<String, dynamic>? _getComponentMetadata(
    int taskId,
    InspectionTypeDetailsController controller,
  ) {
    for (final entry in controller.groupedTasks.entries) {
      final categoryTasks = entry.value;
      for (final task in categoryTasks) {
        final comp = task["components"];
        if (comp != null && comp["itcId"] == taskId) {
          return {
            "itcId": comp["itcId"],
            "itcName": comp["itcName"],
            "categoryId": entry.key,
            "categoryName":
                task["categoryName"] ?? comp["categoryName"] ?? "General Inspection",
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
                comp["customerComments"] ?? task["customerComments"],
          };
        }
      }
    }
    for (final comp in controller.allTaskComponents) {
      if (comp != null && comp["itcId"] == taskId) {
        return {
          "itcId": comp["itcId"],
          "itcName": comp["itcName"],
          "categoryId": comp["categoryId"] ?? 0,
          "categoryName": comp["categoryName"] ?? "Custom Inspection",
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
          "customerComments": comp["customerComments"],
        };
      }
    }
    return null;
  }

  Widget _inspectionShimmer() {
    return Shimmer(
      duration: const Duration(seconds: 15),
      interval: const Duration(seconds: 500),
      color: Colors.white,
      colorOpacity: 0.3,
      enabled: true,
      direction: const ShimmerDirection.fromLTRB(),
      child: Container(
        height: 150,
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: Colors.grey.shade300,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(height: 14, width: 150, color: Colors.grey.shade400),
            const SizedBox(height: 10),
            Container(height: 12, width: double.infinity, color: Colors.grey),
            const SizedBox(height: 6),
            Container(height: 12, width: 200, color: Colors.grey),
          ],
        ),
      ),
    );
  }

  Widget _buildSmallWaveMic(InspectionTypeDetailsController controller) {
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
}
