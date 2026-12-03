import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inspection/controller/authentication_%20controller.dart';
import 'package:http/http.dart' as http;
import 'package:inspection/apiServices/api_services.dart';
import 'package:inspection/controller/basicInsp_controller.dart';
import 'package:inspection/controller/basicInspectionReport_controller.dart';
import 'package:inspection/controller/customerDetails_controller.dart';
import 'package:inspection/controller/jobCardDetails_controller.dart';
import 'package:inspection/controller/signatureSpeech_controller%20.dart' show SignatureSpeechController;
import 'package:inspection/controller/vehicleDetails_controller.dart';
import 'package:inspection/controller/vehicleEssential_controller.dart';
import 'package:inspection/utils/constant/appTextStyle_constants.dart';
import 'package:inspection/view/basicInspection_screen/basicinspection_previw.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:signature/signature.dart';
import 'package:inspection/view/global_widgets/customAppBar.dart';
import 'package:inspection/view/global_widgets/customButtonWidget.dart';
import 'package:inspection/view/global_widgets/smart_signature_pad.dart';
import 'package:inspection/utils/constant/color_constants.dart';
import 'package:inspection/utils/custom_toast.dart';
import 'package:inspection/utils/network_sync_manager.dart';
import 'package:inspection/utils/local_upload_storage_service.dart';
import 'package:inspection/view/widgets/offline_sync_status_badge.dart';

import 'package:inspection/view/widgets/job_upload_status_widget.dart';
import 'package:inspection/view/inspection_screen/widgets/confirm_submission_dialog.dart';
import 'package:inspection/utils/bodyshop_referral_helper.dart';
import 'package:inspection/utils/whatsapp_status_watcher.dart';

class SignatureScreen extends StatefulWidget {
  final int jobId;
  const SignatureScreen({super.key, required this.jobId});

  @override
  State<SignatureScreen> createState() => _SignatureScreenState();
}

class _SignatureScreenState extends State<SignatureScreen> {
  late SignatureController _controller;
  late SignatureController _customerSignatureController;
  late TextEditingController _additionalCommentController;
  bool _isCommentInitialized = false;
  bool _isCustomerPresent = false;
  bool _isSubmitting = false;
  bool _isSyncComplete = false;
  bool _isOnline = true;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;

  Future<void> _checkInitialConnectivity() async {
    try {
      final connectivity = await Connectivity().checkConnectivity();
      final hasNet = connectivity.any((r) => r != ConnectivityResult.none);
      if (mounted) {
        setState(() => _isOnline = hasNet);
      }
      if (hasNet) {
        final canReach = await NetworkSyncManager().checkInternetConnection();
        if (mounted) {
          setState(() => _isOnline = canReach);
        }
      }
    } catch (_) {}
  }

  Future<void> _fetchCustomerComplaint() async {
    // 1. Check in-memory JobcarddetailsController first
    final jobCardCtrl = context.read<JobcarddetailsController>();
    final inMemoryComplaint =
        jobCardCtrl.jobCardData?['jobcard']?['customerComplaint']?.toString();
    if (inMemoryComplaint != null &&
        inMemoryComplaint.trim().isNotEmpty &&
        mounted) {
      if (_additionalCommentController.text.trim().isEmpty) {
        setState(() {
          _additionalCommentController.text = inMemoryComplaint.trim();
          _isCommentInitialized = true;
        });
      }
    }

    // 2. Fetch fresh customer complaint from API
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('userToken');
      final response = await http.post(
        Uri.parse(ApiServices.getCustomerVehicleByJobId),
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $token",
        },
        body: jsonEncode({"jobId": widget.jobId}),
      );
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        final jobcard = decoded['data']?['jobcard'];
        if (jobcard != null && jobcard['customerComplaint'] != null) {
          final complaint = jobcard['customerComplaint'].toString().trim();
          if (complaint.isNotEmpty && mounted) {
            setState(() {
              _additionalCommentController.text = complaint;
              _isCommentInitialized = true;
            });
            return;
          }
        }
      }
    } catch (_) {}

    // 3. Fallback to basic report controller
    if (mounted && _additionalCommentController.text.trim().isEmpty) {
      final reportCtrl = context.read<BasicInspectionReportController>();
      final reportComment = reportCtrl.additionalCommentsController.text.trim();
      if (reportComment.isNotEmpty) {
        setState(() {
          _additionalCommentController.text = reportComment;
          _isCommentInitialized = true;
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _checkInitialConnectivity();
    _connectivitySubscription = Connectivity()
        .onConnectivityChanged
        .listen((List<ConnectivityResult> results) {
      final hasNet = results.any((r) => r != ConnectivityResult.none);
      if (mounted && _isOnline != hasNet) {
        setState(() => _isOnline = hasNet);
      }
      if (hasNet) {
        NetworkSyncManager().checkInternetConnection().then((canReach) {
          if (mounted && _isOnline != canReach) {
            setState(() => _isOnline = canReach);
          }
        });
      }
    });
    _additionalCommentController = TextEditingController();
    _controller = SignatureController(
      penStrokeWidth: 4,
      penColor: Colors.black,
      exportBackgroundColor: Colors.white,
    );
    _customerSignatureController = SignatureController(
      penStrokeWidth: 4,
      penColor: Colors.black,
      exportBackgroundColor: Colors.white,
    );
    _fetchCustomerComplaint();
    Future.microtask(() async {
      final reportCtrl = context.read<BasicInspectionReportController>();
      await reportCtrl.getBasicInspection(
        widget.jobId,
        forceRefresh: true,
      );
      if (mounted && _additionalCommentController.text.trim().isEmpty) {
        final comment = reportCtrl.additionalCommentsController.text.trim();
        if (comment.isNotEmpty) {
          _additionalCommentController.text = comment;
          _isCommentInitialized = true;
        }
      }
    });
  }

  Future<File?> _saveSignature() async {
    if (_controller.isEmpty) {
      CustomToast.showWarning(context, "Please provide a signature");
      return null;
    }
    final bytes = await _controller.toPngBytes();
    if (bytes == null) return null;
    final dir = await getApplicationDocumentsDirectory();
    final file = File(
      '${dir.path}/signature_${DateTime.now().millisecondsSinceEpoch}.png',
    );
    await file.writeAsBytes(bytes);
    return file;
  }

  Future<File?> _saveCustomerSignature() async {
    if (_customerSignatureController.isEmpty) {
      CustomToast.showWarning(context, "Please provide customer signature");
      return null;
    }
    final bytes = await _customerSignatureController.toPngBytes();
    if (bytes == null) return null;
    final dir = await getApplicationDocumentsDirectory();
    final file = File(
      '${dir.path}/customer_signature_${DateTime.now().millisecondsSinceEpoch}.png',
    );
    await file.writeAsBytes(bytes);
    return file;
  }

  @override
  void dispose() {
    _connectivitySubscription?.cancel();
    _additionalCommentController.dispose();
    _controller.dispose();
    _customerSignatureController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isCommentInitialized && _additionalCommentController.text.trim().isEmpty) {
      final basicReportController = context.read<BasicInspectionReportController>();
      if (!basicReportController.isLoading &&
          basicReportController.loadedJobId == widget.jobId) {
        final comment = basicReportController.additionalCommentsController.text.trim();
        if (comment.isNotEmpty) {
          _additionalCommentController.text = comment;
          _isCommentInitialized = true;
        }
      }
    }
    context.read<BasicinspController>();
    return PopScope(
      canPop: !_isSubmitting,
      onPopInvoked: (_) async {
        if (_isSubmitting) return;
        if (await _showExitConfirmation()) {
          context.go('/home');
        }
      },
      child: Stack(
        children: [
          Scaffold(
            appBar: CustomAppBar(
              title: "Basic Inspection",
              onBackPress: () async {
                if (_isSubmitting) return;
                if (await _showExitConfirmation()) {
                  context.go('/home');
                }
              },
            ),
            body: Column(
              children: [
                const OfflineSyncStatusBadge(),
                Expanded(
                  child: RefreshIndicator(
                    color: ColorConstants.syanColor,
                    onRefresh: () async {
                      if (_isSubmitting) return;
                      await NetworkSyncManager().syncIfConnected();
                      if (mounted) {
                        await context
                            .read<BasicInspectionReportController>()
                            .getBasicInspection(widget.jobId, forceRefresh: true);
                        await context
                            .read<BasicinspController>()
                            .getBasicInspection(widget.jobId);
                      }
                    },
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.only(bottom: 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          BasicInspectionPreview(jobId: widget.jobId),
                          const SizedBox(height: 12),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              "Customer Complaints",
                              style: ApptextstyleConstants.mediumText(
                                color: ColorConstants.blackColor,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Container(
                              decoration: BoxDecoration(
                                color: ColorConstants.whiteColor,
                                border: Border.all(color: ColorConstants.greyColor),
                                boxShadow: ColorConstants.dashboardboxShadow,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Consumer<SignatureSpeechController>(
                                builder: (context, controller, child) {
                                  return Stack(
                                    alignment: Alignment.topRight,
                                    children: [
                                      TextField(
                                        textCapitalization: TextCapitalization.sentences,
                                        controller: _additionalCommentController,
                                        maxLines: 4,
                                        textInputAction: TextInputAction.newline,
                                        style: ApptextstyleConstants.lightText(
                                          color: ColorConstants.blackColor,
                                          fontSize: 14,
                                        ),
                                        decoration: InputDecoration(
                                          hintText: "Customer Complaints",
                                          hintStyle: ApptextstyleConstants.lightText(
                                            color: ColorConstants.greyColor,
                                            fontSize: 13,
                                          ),
                                          contentPadding: const EdgeInsets.fromLTRB(
                                            12,
                                            12,
                                            50,
                                            12,
                                          ),
                                          border: InputBorder.none,
                                          filled: true,
                                          fillColor: ColorConstants.whiteColor,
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
                                                onPressed: () async {
                                                  await controller.startListening(
                                                    controller:
                                                        _additionalCommentController,
                                                  );
                                                },
                                              ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Row(
                              children: [
                                Text(
                                  "Service Advisor Signature ",
                                  style: ApptextstyleConstants.mediumText(
                                    color: ColorConstants.blackColor,
                                    fontSize: 14,
                                  ),
                                ),
                                Text(
                                  "*",
                                  style: ApptextstyleConstants.boldText(
                                    color: ColorConstants.errorcolor,
                                    fontSize: 18,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: SmartSignaturePad(
                              controller: _controller,
                              height: MediaQuery.of(context).size.height * 0.30,
                              label: "Service Advisor Signature",
                            ),
                          ),
                          const SizedBox(height: 16),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: InkWell(
                              onTap: () {
                                setState(() {
                                  _isCustomerPresent = !_isCustomerPresent;
                                  if (!_isCustomerPresent) {
                                    _customerSignatureController.clear();
                                  }
                                });
                              },
                              borderRadius: BorderRadius.circular(8),
                              child: Row(
                                children: [
                                  SizedBox(
                                    height: 24,
                                    width: 24,
                                    child: Checkbox(
                                      value: _isCustomerPresent,
                                      activeColor: ColorConstants.lightblueColor,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      onChanged: (val) {
                                        setState(() {
                                          _isCustomerPresent = val ?? false;
                                          if (!_isCustomerPresent) {
                                            _customerSignatureController.clear();
                                          }
                                        });
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      "Customer is present for inspection",
                                      style: ApptextstyleConstants.mediumText(
                                        color: ColorConstants.blackColor,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (_isCustomerPresent) ...[
                            const SizedBox(height: 14),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              child: Row(
                                children: [
                                  Text(
                                    "Customer Signature ",
                                    style: ApptextstyleConstants.mediumText(
                                      color: ColorConstants.blackColor,
                                      fontSize: 14,
                                    ),
                                  ),
                                  Text(
                                    "*",
                                    style: ApptextstyleConstants.boldText(
                                      color: ColorConstants.errorcolor,
                                      fontSize: 18,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              child: SmartSignaturePad(
                                controller: _customerSignatureController,
                                height: MediaQuery.of(context).size.height * 0.28,
                                label: "Customer Signature",
                              ),
                            ),
                          ],
                          const SizedBox(height: 20),
                          JobUploadStatusWidget(
                            jobId: widget.jobId,
                            onSyncStatusChanged: (isComplete) {
                              if (mounted && _isSyncComplete != isComplete) {
                                setState(() => _isSyncComplete = isComplete);
                              }
                            },
                          ),
                          const SizedBox(height: 12),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: SizedBox(
                              width: double.infinity,
                              child: Consumer<BasicinspController>(
                                builder: (context, controller, _) {
                                  return CustomButtonWidget(
                                    text: !_isOnline
                                        ? "Waiting for internet connection..."
                                        : (_isSubmitting || controller.isUploading)
                                        ? "Please wait..."
                                        : controller.isCompleted
                                        ? "COMPLETED"
                                        : (!_isSyncComplete ? "Syncing Media Files..." : "SUBMIT"),
                                    textSize: 16,
                                    textColor: Colors.white,
                                    isDisabled:
                                        !_isOnline ||
                                        _isSubmitting ||
                                        controller.isUploading ||
                                        controller.isCompleted ||
                                        !_isSyncComplete,
                                    showLoader: _isSubmitting || controller.isUploading,
                                    onPressed: (!_isOnline ||
                                            _isSubmitting ||
                                            controller.isUploading ||
                                            controller.isCompleted ||
                                            !_isSyncComplete)
                                        ? null
                                        : () async {
                                            if (!_isOnline) return;
                                            if (_isSubmitting) return;
                                            setState(() {
                                              _isSubmitting = true;
                                            });
                                            try {
                                              final isStillOnline = await NetworkSyncManager().checkInternetConnection();
                                              if (!isStillOnline) {
                                                if (mounted) {
                                                  setState(() {
                                                    _isOnline = false;
                                                    _isSubmitting = false;
                                                  });
                                                  CustomToast.showWarning(
                                                    context,
                                                    "No internet connection. Waiting for network...",
                                                  );
                                                }
                                                return;
                                              }
                                              final additionalComment =
                                                  _additionalCommentController.text.trim();
                                              final file = await _saveSignature();
                                              if (file == null) {
                                                if (mounted) setState(() => _isSubmitting = false);
                                                return;
                                              }
                                              File? customerFile;
                                              if (_isCustomerPresent) {
                                                customerFile = await _saveCustomerSignature();
                                                if (customerFile == null) {
                                                  if (mounted) setState(() => _isSubmitting = false);
                                                  return;
                                                }
                                              }
                                              final stats = await LocalUploadStorageService.getJobUploadStats(widget.jobId);
                                              if ((stats['failed'] ?? 0) > 0) {
                                                if (mounted) {
                                                  setState(() => _isSubmitting = false);
                                                  CustomToast.showError(
                                                    context,
                                                    "Some inspection files could not be uploaded. Please retry failed uploads before submitting.",
                                                  );
                                                }
                                                return;
                                              }

                                              // Body Shop referral question (Service Advisor / Admin only).
                                              // Dismissed, or YES without a primary contact -> stay here, nothing submitted.
                                              if (!mounted || !context.mounted) return;
                                              final referral = await BodyShopReferralHelper.ask(context);
                                              if (!referral.proceed) {
                                                if (mounted) setState(() => _isSubmitting = false);
                                                return;
                                              }

                                              controller.currentStage =
                                                  InspectionStage.signature;
                                              controller.setSignatureFile(file);
                                              controller.setCustomerSignatureFile(customerFile);

                                              // Save updated customer complaint to jobcard table directly
                                              try {
                                                await context
                                                    .read<BasicInspectionReportController>()
                                                    .saveCustomerComplaint(
                                                      widget.jobId,
                                                      additionalComment,
                                                    );
                                                if (mounted) {
                                                  context
                                                      .read<JobcarddetailsController>()
                                                      .updateLocalCustomerComplaint(
                                                        additionalComment,
                                                      );
                                                }
                                              } catch (e) {
                                              }

                                              final success = await controller.proceedStep(
                                                jobId: controller.jobId,
                                                status: 3,
                                                additionalComment: additionalComment,
                                                bodyShopReferral: referral.referral,
                                              );
                                              if (!success) {
                                                if (mounted) {
                                                  setState(() => _isSubmitting = false);
                                                  if (controller.lastErrorMessage.isNotEmpty) {
                                                    CustomToast.showError(context, controller.lastErrorMessage);
                                                  }
                                                }
                                                return;
                                              }

                                              final targetJobId = widget.jobId;
                                              controller.isCompleted = true;
                                              // Shows the server's WhatsApp result in a toast once known.
                                              WhatsAppStatusWatcher.watch(
                                                targetJobId,
                                                bodyShopReferral: referral.referral == true,
                                              );
                                              if (!mounted) return;
                                              CustomToast.showSuccess(
                                                context,
                                                BodyShopReferralHelper.submittedMessage(
                                                  "Basic inspection completed successfully.",
                                                  referral,
                                                  customerSigned: customerFile != null,
                                                ),
                                                duration: BodyShopReferralHelper.submittedToastDuration,
                                              );
                                              // Service Advisor's part ends at Jobcard Open: back to the
                                              // dashboard (Job Controller / Admin pick the form and technician).
                                              // Admin and others continue on the job card to the next stage.
                                              if (context.read<AuthenticationController>().isServiceAdvisor) {
                                                context.go('/home');
                                              } else {
                                                context.go(
                                                  '/jobcarddetails',
                                                  extra: targetJobId,
                                                );
                                              }
                                              _clearAllData(context);
                                            } catch (e) {
                                              if (mounted) {
                                                setState(() => _isSubmitting = false);
                                              }
                                            }
                                          },
                                  );
                                },
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_isSubmitting)
            Positioned.fill(
              child: Material(
                type: MaterialType.transparency,
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 4.5, sigmaY: 4.5),
                  child: Container(
                    color: Colors.black.withOpacity(0.55),
                    child: Center(
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 28),
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: ColorConstants.syanColor.withOpacity(0.18),
                            width: 1,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.18),
                              blurRadius: 28,
                              offset: const Offset(0, 10),
                            ),
                            BoxShadow(
                              color: const Color(0xFF0066A6).withOpacity(0.08),
                              blurRadius: 16,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Stack(
                              alignment: Alignment.center,
                              children: [
                                Container(
                                  width: 76,
                                  height: 76,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        ColorConstants.syanColor.withOpacity(0.14),
                                        const Color(0xFF0066A6).withOpacity(0.08),
                                      ],
                                    ),
                                    border: Border.all(
                                      color: ColorConstants.syanColor.withOpacity(0.25),
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 58,
                                  height: 58,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 3.5,
                                    strokeCap: StrokeCap.round,
                                    valueColor: const AlwaysStoppedAnimation<Color>(
                                      ColorConstants.syanColor,
                                    ),
                                    backgroundColor: ColorConstants.syanColor.withOpacity(0.12),
                                  ),
                                ),
                                const Icon(
                                  Icons.cloud_upload_rounded,
                                  size: 28,
                                  color: Color(0xFF0066A6),
                                ),
                              ],
                            ),
                            const SizedBox(height: 20),
                            Text(
                              "Submitting Inspection",
                              style: ApptextstyleConstants.boldText(
                                color: ColorConstants.blackColor,
                                fontSize: 18,
                              ).copyWith(
                                decoration: TextDecoration.none,
                                letterSpacing: -0.3,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              "Finalizing report & synchronizing data",
                              textAlign: TextAlign.center,
                              style: ApptextstyleConstants.mediumText(
                                color: ColorConstants.greyColor,
                                fontSize: 13,
                              ).copyWith(
                                decoration: TextDecoration.none,
                                height: 1.4,
                              ),
                            ),
                            const SizedBox(height: 18),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: ColorConstants.syanColor.withOpacity(0.08),
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(
                                  color: ColorConstants.syanColor.withOpacity(0.25),
                                  width: 1,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      strokeCap: StrokeCap.round,
                                      valueColor: const AlwaysStoppedAnimation<Color>(
                                        ColorConstants.syanColor,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Text(
                                    "Please wait, do not close the app",
                                    style: ApptextstyleConstants.regularText(
                                      color: const Color(0xFF0066A6),
                                      fontSize: 12,
                                    ).copyWith(
                                      decoration: TextDecoration.none,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSmallWaveMic(SignatureSpeechController controller) {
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

  void _clearAllData(BuildContext context) {
    final basicCtrl = context.read<BasicinspController>();
    LocalUploadStorageService.clearJobCache(basicCtrl.jobId);

    final customerCtrl = context.read<CustomerDetailsController>();
    final jobCtrl = context.read<JobcarddetailsController>();
    final vehicleCtrl = context.read<VehicleDetailsController>();
    final essentialCtrl = context.read<VehicleessentialController>();
    customerCtrl.mobileNumController.clear();
    customerCtrl.vehiclePlateController.clear();
    customerCtrl.selectedVehicle = null;
    customerCtrl.filteredVehicles.clear();
    customerCtrl.customerStatusLabel = "";
    essentialCtrl.clearData();
    vehicleCtrl.clearAll(context);
    jobCtrl.reset();
  }

  Future<bool> _showExitConfirmation() async {
    final res = await ConfirmSubmissionDialog.showDiscard(context);
    return res ?? false;
  }
}
