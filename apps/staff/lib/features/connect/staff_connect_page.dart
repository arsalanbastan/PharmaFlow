import '../price_increases/staff_price_increases_page.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:connect_ui/connect_view.dart';
import '../../core/auth/staff_auth_token_storage.dart';
import '../../core/auth/staff_auth_user.dart';

class StaffConnectPage extends StatefulWidget {
  const StaffConnectPage({super.key, required this.user, this.initialMessageId,this.initialTaskId});
  final String? initialTaskId;
  final String? initialMessageId;
  final StaffAuthUser user;
  @override
  State<StaffConnectPage> createState() => _StaffConnectPageState();
}

class _StaffConnectPageState extends State<StaffConnectPage> {
  final _client = http.Client();
  static const _base = String.fromEnvironment('PHARMAFLOW_API_BASE_URL',
    defaultValue: 'https://naughty-haslett-zvtszb2yr.liara.run/api/v1');
  @override
  void dispose() { _client.close(); super.dispose(); }

  Future<dynamic> _request(String method, String path, {Object? body, Map<String,String>? query}) async {
    final session = await StaffAuthTokenStorage().load();
    if (session == null || session.user.userId != widget.user.userId) {
      throw StateError('نشست کاربری معتبر نیست.');
    }
    final uri = Uri.parse('$_base$path').replace(queryParameters: query);
    final request = http.Request(method, uri);
    request.headers.addAll({'Authorization':'Bearer ${session.token}','Content-Type':'application/json','Accept':'application/json'});
    if (body != null) request.body = jsonEncode(body);
    final response = await _client.send(request).then(http.Response.fromStream).timeout(const Duration(seconds: 30));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('خطای سرور (${response.statusCode})');
    }
    return response.bodyBytes.isEmpty ? null : jsonDecode(utf8.decode(response.bodyBytes));
  }

  @override
  Widget build(BuildContext context) => ConnectView(userId: widget.user.userId,
    manager: widget.user.role == 'MANAGER', request: _request, initialMessageId: widget.initialMessageId, initialTaskId: widget.initialTaskId,
    openPriceNotice:(ctx,id) async { await Navigator.of(ctx).push(MaterialPageRoute<void>(builder:(_)=>Scaffold(appBar:AppBar(title:const Text('اطلاعیه افزایش قیمت')),body:StaffPriceIncreasesPage(canConfirm:widget.user.isStaff,initialNoticeId:id)))); });
}
