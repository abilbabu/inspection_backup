import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:inspection/utils/inspection_round_helper.dart';
import 'package:inspection/utils/permission_service.dart';
import 'package:http/http.dart' as http;
import 'package:inspection/apiServices/api_services.dart';
import 'package:inspection/controller/inspectionFormController.dart';
import 'package:inspection/model/apiResponsModel.dart';
import 'package:inspection/model/inspectionTaskModel.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

class InspectionTypeDetailsController extends ChangeNotifier {
  static List<Map<String, dynamic>> _cachedTaskCategoryList = [];
  static List<dynamic> _cachedComponentList = [];

  String inspectionFormName = "";
  List<Map<String, dynamic>> taskMapping = [];
  List<Map<String, dynamic>> taskCategoryList = [];
  Map<int, List<Map<dynamic, dynamic>>> groupedTasks = {};
  Map<int, List<Map<dynamic, dynamic>>> _unfilteredGroupedTasks = {};
  List<dynamic> allTaskComponents = [];
  List<dynamic> filteredTaskComponents = [];
  List<dynamic> suggestionTaskComponents = [];

  bool isLoading = false;
  bool isSearching = false;
  bool isSearchingAssigned = false;
  String _lastAssignedQuery = '';

  Timer? _debounceTimer;
  String _lastQuery = '';
  final SpeechToText _speechToText = SpeechToText();

  bool speechEnabled = false;
  bool isListening = false;
  Timer? silenceTimer;

  String _baseText = "";
  String _currentSpeech = "";

  TextEditingController? _speechController;

  Future<void> initSpeech([BuildContext? context]) async {
    if (context != null) {
      final hasMic = await PermissionService.instance.requestMicrophonePermission(context);
      if (!hasMic) return;
    }
    speechEnabled = await _speechToText.initialize();
    notifyListeners();
  }

  void startSilenceTimer() {
    silenceTimer?.cancel();

    silenceTimer = Timer(const Duration(seconds: 2), () async {
      if (isListening) {
        await stopListening();
      }
    });
  }

  Future<void> startListening({
    required TextEditingController controller,
    BuildContext? context,
  }) async {
    if (context != null) {
      final hasMic = await PermissionService.instance.requestMicrophonePermission(context);
      if (!hasMic) return;
    }

    if (!speechEnabled) {
      speechEnabled = await _speechToText.initialize();
    }

    if (!speechEnabled) return;

    _speechController = controller;

    // Save existing note
    _baseText = controller.text.trim();

    _currentSpeech = "";

    isListening = true;
    notifyListeners();

    await _speechToText.listen(
      listenMode: ListenMode.dictation,
      partialResults: true,
      cancelOnError: true,
      onResult: onSpeechResult,
    );
  }

  void onSpeechResult(SpeechRecognitionResult result) {
    startSilenceTimer();

    if (_speechController == null) return;

    _currentSpeech = result.recognizedWords.trim();

    if (_baseText.isEmpty) {
      _speechController!.text = _currentSpeech;
    } else {
      _speechController!.text = "$_baseText $_currentSpeech";
    }

    _speechController!.selection = TextSelection.fromPosition(
      TextPosition(offset: _speechController!.text.length),
    );

    if (result.finalResult) {
      stopListening();
    }

    notifyListeners();
  }

  Future<void> stopListening() async {
    await _speechToText.stop();

    isListening = false;

    // Save the final text so the next recording appends after it
    _baseText = _speechController?.text.trim() ?? "";

    notifyListeners();
  }

  @override
  void dispose() {
    silenceTimer?.cancel();
    _speechToText.stop();
    super.dispose();
  }

  void searchTaskComponents(String query) {
    _debounceTimer?.cancel();
    if (query.trim() == _lastQuery) return;
    if (query.trim().isEmpty) {
      _lastQuery = '';
      filteredTaskComponents = List.from(allTaskComponents);
      isSearching = false;
      notifyListeners();
      return;
    }
    isSearching = true;
    notifyListeners();
    _debounceTimer = Timer(const Duration(milliseconds: 400), () async {
      await _fetchSearchResults(query.trim());
    });
  }

  Future<void> _fetchSearchResults(String query) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final userToken = prefs.getString('userToken');
      if (userToken == null || userToken.isEmpty) {
        isSearching = false;
        notifyListeners();
        return;
      }
      final uri = Uri.parse(
        ApiServices.componentSearch,
      ).replace(queryParameters: {"query": query});
      final response = await http.get(
        uri,
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $userToken",
        },
      );
      final result = jsonDecode(response.body);
      final data = result["data"];
      if (data != null && result["statusCode"] == 200) {
        _lastQuery = query;
        filteredTaskComponents = List.from(data);
      }
    } finally {
      isSearching = false;
      notifyListeners();
    }
  }

  void selectSuggestion(String name) {
    filteredTaskComponents = allTaskComponents.where((item) {
      return (item["itcName"] ?? "").toString().toLowerCase().contains(
        name.toLowerCase(),
      );
    }).toList();
    suggestionTaskComponents = [];
    notifyListeners();
  }

  Future<ApiResponse> getInspectionDetailsById(int jobId) async {
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      final userToken = prefs.getString('userToken');
      if (userToken == null || userToken.isEmpty) {
        return ApiResponse(success: false, status: "Unauthorized");
      }
      final response = await http.post(
        Uri.parse(ApiServices.getInspectionDetailsById),
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $userToken",
        },
        body: jsonEncode({"jobId": jobId}),
      );
      // log(response.body);
      final result = jsonDecode(response.body);
      final data = result["data"];
      if (data == null) {
        return ApiResponse(
          success: false,
          statusCode: result["statusCode"],
          status: "No data",
          timeStamp: result["timeStamp"],
        );
      }
      // A job card can hold several sequential inspection rounds; every
      // consumer of this response (form prefill, custom/re-inspection
      // matching, reassigned page) works on the active round only.
      if (data is Map && data["inspections"] is List) {
        data["inspections"] = InspectionRoundHelper.activeRoundInspections(
          data["inspections"] as List,
          jobRound: InspectionRoundHelper.jobRoundOf(data),
        );
      }
      return ApiResponse(
        success: result["statusCode"] == 200,
        statusCode: result["statusCode"],
        timeStamp: result["timeStamp"],
        status: result["status"],
        data: data,
      );
    } catch (e) {
      return ApiResponse(success: false, status: "Unexpected Error");
    } finally {
      notifyListeners();
    }
  }

  // void applySavedCustomInspection(
  //   Map<String, dynamic> data,
  //   InspectionFormController formController,
  // ) {
  //   log("DATA+++++");
  //   print(data);
  //   log("+++++++++++++++++++++");
  //   final inspections = data["inspections"] ?? [];
  //   for (final inspection in inspections) {
  //     final completedTasks = inspection["completedTasks"] ?? [];
  //     for (final savedTask in completedTasks) {
  //       final int taskId = savedTask["viTaskId"];
  //       final component = allTaskComponents.firstWhere(
  //         (e) => e["itcId"] == taskId,
  //         orElse: () => null,
  //       );
  //       if (component != null) {
  //         formController.updateTask(
  //           InspectionTaskData(
  //             jobId: data["jobId"],
  //             taskId: taskId,
  //             formId: inspection["inspectionFormId"],
  //             condition: savedTask["viGood"] == true
  //                 ? "Good"
  //                 : savedTask["viRepair"] == true
  //                 ? "Repair"
  //                 : savedTask["viReplace"] == true
  //                 ? "Replace"
  //                 : savedTask["viPoor"] == true
  //                 ? "Poor"
  //                 : savedTask["viNotApplicable"] == true
  //                 ? "N/A"
  //                 : null,
  //             note: savedTask["viNote"] ?? "",
  //             description: savedTask["viDescription"] ?? "",
  //             inserted: true,
  //             isSaved: true,
  //           ),
  //         );
  //         formController.markTaskSaved(taskId);
  //       }
  //     }
  //   }
  //   notifyListeners();
  // }

  void applySavedCustomInspection(
    Map<String, dynamic> data,
    InspectionFormController formController,
  ) {
    final inspections = data["inspections"] ?? [];
    final List<InspectionTaskData> tasksToUpdate = [];
    final Set<int> savedIdsToMark = {};

    for (final inspection in inspections) {
      // Custom Inspection only
      if (inspection["inspectionFormId"] != null &&
          inspection["inspectionFormId"] != 0) {
        continue;
      }

      final int vimInspectionType = inspection["master"]?["vimInspectionType"] ?? 0;

      // For custom re-inspection runs (type == 2): do NOT prefill data.
      // The re-inspection page will call prepareTaskForReInspection to present
      // these cards fresh, exactly like the predefined re-inspection flow.
      if (vimInspectionType == 2) {
        continue;
      }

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
            } else if (item.containsKey("viTaskId")) {
              completedTasks.add(item);
            }
          }
        }
      }

      for (final savedTask in completedTasks) {
        if (savedTask is! Map) continue;
        final rawId = savedTask["viTaskId"] ??
            savedTask["itcId"] ??
            savedTask["taskId"] ??
            savedTask["viInspectionTaskId"];
        final int? taskId = rawId is num
            ? rawId.toInt()
            : int.tryParse(rawId?.toString() ?? "");
        if (taskId == null) continue;

        final double reTime =
            double.tryParse(
              savedTask["viReInspectionTime"]?.toString() ??
                  savedTask["vi_re_inspection_time"]?.toString() ??
                  "",
            ) ??
            0.0;
        final bool isReInspectionItem = savedTask["viReInspection"] == true ||
            savedTask["viReInspection"] == 1 ||
            savedTask["viReInspection"]?.toString() == "true" ||
            savedTask["viReInspection"]?.toString() == "1" ||
            savedTask["vi_re_inspection"] == true ||
            savedTask["vi_re_inspection"] == 1 ||
            savedTask["vi_re_inspection"]?.toString() == "true" ||
            savedTask["vi_re_inspection"]?.toString() == "1" ||
            reTime > 0.0;

        // Skip prefilling re-inspection-flagged items from the initial run
        // (they will be handled fresh by the re-inspection flow)
        if (isReInspectionItem) {
          continue;
        }

        final List rawAttachments = List.from(savedTask["attachments"] ?? []);
        final List attachments = List.from(rawAttachments);
        attachments.sort((a, b) {
          final idA = a["iaId"] ?? a["iaInspectionImageId"] ?? a["id"] ?? 0;
          final idB = b["iaId"] ?? b["iaInspectionImageId"] ?? b["id"] ?? 0;
          if (idA is num && idB is num && idA != 0 && idB != 0) {
            return idB.compareTo(idA);
          }
          return 0;
        });
        if (attachments.isEmpty && rawAttachments.isNotEmpty) {
          attachments.addAll(rawAttachments.reversed);
        }

        String? videoUrl;
        final List<String?> imageUrl = List<String?>.filled(3, null);
        String? audioUrl;
        for (final a in attachments) {
          final rawType = a["iaType"] ?? a["type"];
          final int type = rawType is num
              ? rawType.toInt()
              : int.tryParse(rawType?.toString() ?? "") ?? 0;
          final String? url = (a["iaUrl"] ?? a["url"])?.toString();
          if (type == 0) {
            if (url != null && url.isNotEmpty) {
              final rawSlot = a["iaImageType"] ?? a["imageType"] ?? a["ia_image_type"];
              int slotIndex = 0;
              if (rawSlot != null) {
                slotIndex = int.tryParse(rawSlot.toString()) ?? 0;
              }
              if (slotIndex >= 0 && slotIndex < 3) {
                if (imageUrl[slotIndex] == null) {
                  imageUrl[slotIndex] = url;
                }
              }
            }
          } else if (type == 1) {
            audioUrl ??= url;
          } else if (type == 2) {
            videoUrl ??= url;
          }
        }

        tasksToUpdate.add(
          InspectionTaskData(
            jobId: data["jobId"],
            taskId: taskId,
            formId: null,
            condition: _asBool(savedTask["viGood"])
                ? "Good"
                : _asBool(savedTask["viRepair"])
                ? "Repair"
                : _asBool(savedTask["viReplace"])
                ? "Replace"
                : _asBool(savedTask["viPoor"])
                ? "Poor"
                : _asBool(savedTask["viNotApplicable"])
                ? "N/A"
                : null,
            note: savedTask["viNote"] ?? "",
            description: savedTask["viDescription"] ?? "",
            imageUrls: imageUrl.any((u) => u != null) ? imageUrl : null,
            audioUrl: audioUrl,
            videoUrl: videoUrl,
            inserted: true,
            isSaved: true,
          ),
        );
        savedIdsToMark.add(taskId);
      }
    }

    if (tasksToUpdate.isNotEmpty) {
      formController.batchUpdateTasks(tasksToUpdate, savedIdsToMark, {});
    }
    notifyListeners();
  }

  /// Request already running (shared so the same list is not fetched twice at once,
  /// e.g. the screen's own call plus loadPage(), or a quick double tap).
  Future<ApiResponse>? _componentListInFlight;

  Future<ApiResponse> getComponentList() {
    final pending = _componentListInFlight;
    if (pending != null) return pending;
    final request = _loadComponentList().whenComplete(() {
      _componentListInFlight = null;
    });
    _componentListInFlight = request;
    return request;
  }

  Future<ApiResponse> _loadComponentList() async {
    if (allTaskComponents.isNotEmpty) {
      return ApiResponse(
        success: true,
        statusCode: 200,
        status: "Success",
        data: allTaskComponents,
      );
    }
    if (_cachedComponentList.isNotEmpty) {
      allTaskComponents = List.from(_cachedComponentList);
      filteredTaskComponents = List.from(_cachedComponentList);
      return ApiResponse(
        success: true,
        statusCode: 200,
        status: "Success",
        data: allTaskComponents,
      );
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      final userToken = prefs.getString('userToken');
      if (userToken == null || userToken.isEmpty) {
        return ApiResponse(success: false, status: "Unauthorized");
      }

      final response = await http.get(
        Uri.parse(ApiServices.componentList),
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $userToken",
        },
      );
      final result = jsonDecode(response.body);
      final data = result["data"];
      if (data == null) {
        return ApiResponse(
          success: false,
          statusCode: result["statusCode"],
          status: "No data",
          timeStamp: result["timeStamp"],
        );
      }
      allTaskComponents = List.from(data);
      filteredTaskComponents = List.from(data);
      _cachedComponentList = List.from(data);
      return ApiResponse(
        success: result["statusCode"] == 200,
        statusCode: result["statusCode"],
        timeStamp: result["timeStamp"],
        status: result["status"],
        data: data,
      );
    } catch (e) {
      return ApiResponse(success: false, status: "Unexpected Error");
    } finally {
      notifyListeners();
    }
  }

  Future<bool> changeStatus({required int jobId, int status = 6}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString("userToken");
      final response = await http.post(
        Uri.parse(ApiServices.statusChange),
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $token",
        },
        body: jsonEncode({
          "jobId": jobId,
          "status": status,
          "vimIfMasterId": "",
          "assigneeId": "",
        }),
      );
      if (response.statusCode == 200) {
        return true;
      }
      return false;
    } catch (e) {
      return false;
    }
  }

  void applySavedInspection(
    Map<String, dynamic> data,
    InspectionFormController formController,
  ) {
    final inspections = data["inspections"] ?? [];
    if (inspections.isEmpty) {
      return;
    }

    final Map<int, Map<String, dynamic>> componentByItcId = {};
    groupedTasks.forEach((categoryId, taskList) {
      for (final task in taskList) {
        final components = task["components"];
        if (components != null && components["itcId"] != null) {
          final int id = components["itcId"] is int
              ? components["itcId"]
              : int.tryParse(components["itcId"].toString()) ?? 0;
          if (id != 0) {
            componentByItcId[id] = components;
          }
        }
      }
    });

    for (final task in allTaskComponents) {
      final int id = task["itcId"] is int
          ? task["itcId"]
          : int.tryParse(task["itcId"].toString()) ?? 0;
      if (id != 0) {
        componentByItcId.putIfAbsent(id, () => task);
      }
    }

    final List<InspectionTaskData> tasksToUpdate = [];
    final Set<int> savedIdsToMark = {};

    for (final inspection in inspections) {
      final int vimInspectionType = inspection["master"]?["vimInspectionType"] ?? 0;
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
            } else if (item.containsKey("viTaskId")) {
              completedTasks.add(item);
            }
          }
        }
      }

      for (final savedTask in completedTasks) {
        if (savedTask is! Map) continue;
        final rawId = savedTask["viTaskId"] ??
            savedTask["itcId"] ??
            savedTask["taskId"] ??
            savedTask["viInspectionTaskId"];
        final int? savedTaskId = rawId is num
            ? rawId.toInt()
            : int.tryParse(rawId?.toString() ?? "");
        if (savedTaskId == null) continue;

        final double reTime =
            double.tryParse(
              savedTask["viReInspectionTime"]?.toString() ??
                  savedTask["vi_re_inspection_time"]?.toString() ??
                  "",
            ) ??
            0.0;
        final bool isReInspectionItem = savedTask["viReInspection"] == true ||
            savedTask["viReInspection"] == 1 ||
            savedTask["viReInspection"]?.toString() == "true" ||
            savedTask["viReInspection"]?.toString() == "1" ||
            savedTask["vi_re_inspection"] == true ||
            savedTask["vi_re_inspection"] == 1 ||
            savedTask["vi_re_inspection"]?.toString() == "true" ||
            savedTask["vi_re_inspection"]?.toString() == "1" ||
            reTime > 0.0;

        // Skip prefilling for reinspection items if this is the initial/previous run (type != 2)
        if (isReInspectionItem && vimInspectionType != 2) {
          continue;
        }

        final List rawAttachments = List.from(savedTask["attachments"] ?? []);
        final List attachments = List.from(rawAttachments);
        attachments.sort((a, b) {
          final idA = a["iaId"] ?? a["iaInspectionImageId"] ?? a["id"] ?? 0;
          final idB = b["iaId"] ?? b["iaInspectionImageId"] ?? b["id"] ?? 0;
          if (idA is num && idB is num && idA != 0 && idB != 0) {
            return idB.compareTo(idA);
          }
          return 0;
        });
        if (attachments.isEmpty && rawAttachments.isNotEmpty) {
          attachments.addAll(rawAttachments.reversed);
        }

        String? videoUrl;
        final List<String?> imageUrl = List<String?>.filled(3, null);
        String? audioUrl;
        for (final a in attachments) {
          final rawType = a["iaType"] ?? a["type"];
          final int type = rawType is num
              ? rawType.toInt()
              : int.tryParse(rawType?.toString() ?? "") ?? 0;
          final String? url = (a["iaUrl"] ?? a["url"])?.toString();
          if (type == 0) {
            if (url != null && url.isNotEmpty) {
              final rawSlot = a["iaImageType"] ?? a["imageType"] ?? a["ia_image_type"];
              int slotIndex = 0;
              if (rawSlot != null) {
                slotIndex = int.tryParse(rawSlot.toString()) ?? 0;
              }
              if (slotIndex >= 0 && slotIndex < 3) {
                if (imageUrl[slotIndex] == null) {
                  imageUrl[slotIndex] = url;
                }
              }
            }
          } else if (type == 1) {
            audioUrl ??= url;
          } else if (type == 2) {
            videoUrl ??= url;
          }
        }

        final components = componentByItcId[savedTaskId];
        if (components != null) {
          components["viGood"] = savedTask["viGood"];
          components["viRepair"] = savedTask["viRepair"];
          components["viReplace"] = savedTask["viReplace"];
          components["viPoor"] = savedTask["viPoor"];
          components["viNotApplicable"] =
              savedTask["viNotApplicable"] ?? false;
          components["viNote"] = savedTask["viNote"];
          components["viDescription"] = savedTask["viDescription"];
          components["viReInspection"] =
              savedTask["viReInspection"] ?? false;
          components["attachments"] = attachments;
        }

        final categoryId = components?["categoryId"];
        tasksToUpdate.add(
          InspectionTaskData(
            categoryId: categoryId is int ? categoryId : null,
            jobId: data["jobId"],
            taskId: savedTaskId,
            formId: inspection["inspectionFormId"],
            condition: _asBool(savedTask["viGood"])
                ? "Good"
                : _asBool(savedTask["viRepair"])
                ? "Repair"
                : _asBool(savedTask["viReplace"])
                ? "Replace"
                : _asBool(savedTask["viPoor"])
                ? "Poor"
                : _asBool(savedTask["viNotApplicable"])
                ? "N/A"
                : null,
            note: savedTask["viNote"] ?? "",
            description: savedTask["viDescription"] ?? "",
            imageUrls: imageUrl.any((u) => u != null) ? imageUrl : null,
            audioUrl: audioUrl,
            videoUrl: videoUrl,
            inserted: true,
            isSaved: true,
          ),
        );
        savedIdsToMark.add(savedTaskId);
      }
    }

    if (tasksToUpdate.isNotEmpty) {
      formController.batchUpdateTasks(tasksToUpdate, savedIdsToMark, {});
    }
    notifyListeners();
  }

  Future<ApiResponse> postInspectionTypeDetails(int inspectionFormId, {String? query, bool updateLoading = true}) async {
    if (updateLoading) {
      isLoading = true;
      notifyListeners();
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString("userToken");
      final url = Uri.parse(ApiServices.postInspectionFormById);
      final response = await http.post(
        url,
        headers: {
          "Authorization": "Bearer $token",
          "Content-Type": "application/json",
        },
        body: jsonEncode({
          "inspectionFormId": inspectionFormId,
          if (query != null && query.isNotEmpty) "query": query,
        }),
      );
      final responseBody = jsonDecode(response.body);
      final data = responseBody["data"];
      inspectionFormName = data?["inspectionFormName"] ?? "";
      final taskMappings = List<Map<String, dynamic>>.from(
        data?["componentMappings"] ?? [],
      );
      final categoryIds = taskMappings
          .map((t) => t["inspectionFormComponentCategoryId"])
          .whereType<int>()
          .toSet();
      groupedTasks.clear();
      final taskCategoryList = await getTaskCategoryList();
      for (final categoryId in categoryIds) {
        final categoryMeta = taskCategoryList.firstWhere(
          (c) => c['taskCategoryId'] == categoryId,
          orElse: () => {},
        );
        final mappingsForCategory = taskMappings.where(
          (m) => m["inspectionFormComponentCategoryId"] == categoryId,
        );
        final List<Map<String, dynamic>> mergedTasks = [];
        for (final mapping in mappingsForCategory) {
          final components = Map<String, dynamic>.from(
            mapping["taskComponent"] ?? {},
          );
          if (components.isEmpty) {
            continue;
          }
          final merged = <String, dynamic>{
            "categoryId": categoryId,
            "categoryName":
                categoryMeta['taskCategoryName'] ?? 'Category $categoryId',
            "components": components,
          };
          mergedTasks.add(merged);
        }
        groupedTasks[categoryId] = mergedTasks;
      }
      if (query == null || query.isEmpty) {
        _unfilteredGroupedTasks = Map.from(groupedTasks);
        _lastAssignedQuery = '';
        isSearchingAssigned = false;
      }
      if (updateLoading) {
        isLoading = false;
        notifyListeners();
      }
      return ApiResponse(success: true, status: "Success");
    } catch (e) {
      if (updateLoading) {
        isLoading = false;
        notifyListeners();
      }
      return ApiResponse(success: false, status: e.toString());
    }
  }

  Future<Map<String, dynamic>?> fetchCategoryDetails(int categoryId) async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    String? token = prefs.getString('userToken');
    final url = Uri.parse(ApiServices.postInspectionCategoryDetailsField);
    final response = await http.post(
      url,
      headers: {
        "Authorization": "Bearer $token",
        "Content-Type": "application/json",
      },
      body: jsonEncode({"taskCategoryId": categoryId}),
    );
    if (response.statusCode == 200) {
      final raw = jsonDecode(response.body);
      final data = raw['data'];
      if (data is List && data.isNotEmpty) {
        return {"taskList": data};
      } else {
        return {"taskList": []};
      }
    }
    return null;
  }

  void groupTasksDynamically() {
    groupedTasks.clear();
    for (var task in taskMapping) {
      int categoryId = task["inspectionFormComponentCategoryId"];
      if (!groupedTasks.containsKey(categoryId)) {
        groupedTasks[categoryId] = [];
      }
      groupedTasks[categoryId]!.add(task);
    }
    notifyListeners();
  }

  Future<List<Map<String, dynamic>>> getTaskCategoryList() async {
    if (taskCategoryList.isNotEmpty) {
      return taskCategoryList;
    }
    if (_cachedTaskCategoryList.isNotEmpty) {
      taskCategoryList = List.from(_cachedTaskCategoryList);
      notifyListeners();
      return taskCategoryList;
    }
    final url = Uri.parse(ApiServices.taskCategoryList);
    try {
      SharedPreferences prefs = await SharedPreferences.getInstance();
      String? userToken = prefs.getString('userToken');
      final response = await http.get(
        url,
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $userToken",
        },
      );
      if (response.statusCode == 200) {
        final res = json.decode(response.body);
        taskCategoryList = List<Map<String, dynamic>>.from(res['data']);
        _cachedTaskCategoryList = List.from(taskCategoryList);
        notifyListeners();
        return taskCategoryList;
      } else {
        return [];
      }
    } catch (e) {
      return [];
    }
  }

  Future<ApiResponse?> loadPage({
    required int jobId,
    required int inspectionFormId,
    required InspectionFormController formController,
  }) async {
    isLoading = true;
    _lastAssignedQuery = '';
    isSearchingAssigned = false;
    notifyListeners();
    try {
      final results = await Future.wait([
        getInspectionDetailsById(jobId),
        postInspectionTypeDetails(inspectionFormId, updateLoading: false),
        getComponentList(),
      ]);
      final inspectionResponse = results[0];
      if (inspectionResponse.success == true &&
          inspectionResponse.data != null) {
        applySavedInspection(
          inspectionResponse.data as Map<String, dynamic>,
          formController,
        );
        applySavedCustomInspection(
          inspectionResponse.data as Map<String, dynamic>,
          formController,
        );
      }
      final totalTasks = groupedTasks.values.expand((e) => e).length;
      formController.setTotalTasks(totalTasks);
      return inspectionResponse;
    } catch (e) {
      return null;
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  bool _asBool(dynamic value) {
    if (value == null) return false;
    if (value is bool) return value;
    if (value is num) return value.toInt() == 1;
    return value.toString().toLowerCase() == "true" || value.toString() == "1";
  }

  Future<void> searchAssignedComponents(int inspectionFormId, String query) async {
    _debounceTimer?.cancel();
    if (query.trim() == _lastAssignedQuery) return;

    if (query.trim().isEmpty) {
      _lastAssignedQuery = '';
      groupedTasks = Map.from(_unfilteredGroupedTasks);
      isSearchingAssigned = false;
      notifyListeners();
      return;
    }

    isSearchingAssigned = true;
    notifyListeners();

    _debounceTimer = Timer(const Duration(milliseconds: 400), () async {
      await _fetchAssignedSearchResults(inspectionFormId, query.trim());
    });
  }

  Future<void> _fetchAssignedSearchResults(int inspectionFormId, String query) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final userToken = prefs.getString('userToken');
      if (userToken == null || userToken.isEmpty) {
        isSearchingAssigned = false;
        notifyListeners();
        return;
      }

      final url = Uri.parse(ApiServices.postInspectionFormById);
      final bodyPayload = {
        "inspectionFormId": inspectionFormId,
        "query": query,
      };

      final response = await http.post(
        url,
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $userToken",
        },
        body: jsonEncode(bodyPayload),
      );

      if (response.statusCode == 200) {
        final responseBody = jsonDecode(response.body);
        final data = responseBody["data"];
        if (data != null) {
          _lastAssignedQuery = query;

          final taskMappings = List<Map<String, dynamic>>.from(
            data["componentMappings"] ?? [],
          );
          final categoryIds = taskMappings
              .map((t) => t["inspectionFormComponentCategoryId"])
              .whereType<int>()
              .toSet();

          groupedTasks.clear();
          final taskCategoryList = await getTaskCategoryList();
          for (final categoryId in categoryIds) {
            final categoryMeta = taskCategoryList.firstWhere(
              (c) => c['taskCategoryId'] == categoryId,
              orElse: () => {},
            );
            final mappingsForCategory = taskMappings.where(
              (m) => m["inspectionFormComponentCategoryId"] == categoryId,
            );
            final List<Map<String, dynamic>> mergedTasks = [];
            for (final mapping in mappingsForCategory) {
              final components = Map<String, dynamic>.from(
                mapping["taskComponent"] ?? {},
              );
              if (components.isEmpty) {
                continue;
              }
              _restoreComponentState(components);

              final merged = <String, dynamic>{
                "categoryId": categoryId,
                "categoryName":
                    categoryMeta['taskCategoryName'] ?? 'Category $categoryId',
                "components": components,
              };
              mergedTasks.add(merged);
            }
            groupedTasks[categoryId] = mergedTasks;
          }
        }
      }
    } finally {
      isSearchingAssigned = false;
      notifyListeners();
    }
  }

  void _restoreComponentState(Map<String, dynamic> components) {
    final itcId = components["itcId"];
    if (itcId == null) return;
    for (final categoryId in _unfilteredGroupedTasks.keys) {
      final tasks = _unfilteredGroupedTasks[categoryId];
      if (tasks == null) continue;
      for (final t in tasks) {
        final comp = t["components"];
        if (comp != null && comp["itcId"] == itcId) {
          components["viGood"] = comp["viGood"];
          components["viRepair"] = comp["viRepair"];
          components["viReplace"] = comp["viReplace"];
          components["viPoor"] = comp["viPoor"];
          components["viNotApplicable"] = comp["viNotApplicable"];
          components["viNote"] = comp["viNote"];
          components["viDescription"] = comp["viDescription"];
          components["viReInspection"] = comp["viReInspection"];
          components["attachments"] = comp["attachments"];
          return;
        }
      }
    }
  }
}
