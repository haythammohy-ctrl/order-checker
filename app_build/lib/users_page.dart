import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'api.dart';
import 'design_components.dart';
import 'strings.dart';
import 'theme.dart';

/// رسالة خطأ مفهومة من رسالة الخادم (الدوال بترمي: pin_taken, pin_format, ...).
String mapError(Object e) {
  final m = e is PostgrestException
      ? '${e.code ?? ''} ${e.message} ${e.details ?? ''} ${e.hint ?? ''}'
      : e.toString();
  if (m.contains('app_update_user') || m.contains('app_delete_user')) {
    return tr('err_migration_v6');
  }
  if (m.contains('PGRST202')) return tr('err_user_migrations');
  if (m.contains('last_admin')) return tr('err_last_admin');
  if (m.contains('self_role')) return tr('err_self_role');
  if (m.contains('role_invalid')) return tr('err_role_invalid');
  if (m.contains('pin_taken')) return tr('err_pin_taken');
  if (m.contains('pin_format')) return tr('err_pin_format');
  if (m.contains('name_required')) return tr('err_name');
  if (m.contains('too_many_attempts')) return tr('err_rate_limit');
  if (m.contains('invalid session') || m.contains('28000')) {
    return tr('err_session_expired');
  }
  if (m.contains('forbidden')) return tr('err_forbidden');
  if (m.contains('self_deactivate')) return tr('err_self');
  if (m.contains('requested_exists')) return tr('err_requested_exists');
  if (m.contains('requested_already_imported')) {
    return tr('err_requested_already_imported');
  }
  if (m.contains('requested_incomplete')) return tr('err_requested_incomplete');
  if (m.contains('requested_order_mismatch')) {
    return tr('err_requested_order_mismatch');
  }
  if (m.contains('picked_order_mismatch')) {
    return tr('err_picked_order_mismatch');
  }
  if (m.contains('picked_without_requested')) {
    return tr('err_picked_without_requested');
  }
  if (m.contains('picked_item_mismatch')) return tr('err_picked_item_mismatch');
  if (m.contains('picked_incomplete')) return tr('err_picked_incomplete');
  if (m.contains('picked_below_count')) return tr('err_picked_below_count');
  if (m.contains('order_approved')) return tr('err_order_approved');
  if (m.contains('work_archived')) return tr('err_work_archived');
  if (m.contains('barcode_conflict')) return tr('err_barcode_owner_conflict');
  if (m.contains('duplicate_rows')) return tr('err_duplicate_rows');
  if (m.contains('bad_rows')) return tr('err_import_bad_rows');
  return tr('err_generic');
}

/// صفحة إدارة المستخدمين (للمدير فقط): إنشاء مستخدم، إيقاف/تفعيل، تغيير الرقم السري.
class UsersPage extends StatefulWidget {
  const UsersPage({super.key});
  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  late Future<List<Map<String, dynamic>>> _f = Api.i.listUsers();

  void _reload() => setState(() => _f = Api.i.listUsers());

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _addUser() async {
    final name = TextEditingController();
    final pin = TextEditingController();
    String role = 'checker';
    String? err;
    bool busy = false;
    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Directionality(
          textDirection: Lang.i.dir,
          child: AlertDialog(
            title: Text(tr('add_user')),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: name,
                    autofocus: true,
                    decoration: InputDecoration(labelText: tr('name_label')),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: pin,
                    keyboardType: TextInputType.number,
                    maxLength: 8,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: tr('pin_new'),
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: role,
                    decoration: InputDecoration(labelText: tr('role')),
                    items: [
                      DropdownMenuItem(
                        value: 'checker',
                        child: Text(tr('role_checker')),
                      ),
                      DropdownMenuItem(
                        value: 'admin',
                        child: Text(tr('role_admin')),
                      ),
                    ],
                    onChanged: (v) => setD(() => role = v ?? 'checker'),
                  ),
                  if (err != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(err!, style: const TextStyle(color: badRed)),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx, false),
                child: Text(tr('cancel')),
              ),
              FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        if (name.text.trim().isEmpty) {
                          setD(() => err = tr('err_name'));
                          return;
                        }
                        if (!RegExp(r'^[0-9]{4,8}$').hasMatch(pin.text)) {
                          setD(() => err = tr('err_pin_format'));
                          return;
                        }
                        setD(() {
                          busy = true;
                          err = null;
                        });
                        try {
                          await Api.i.createUser(
                            name.text.trim(),
                            pin.text,
                            role,
                          );
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } catch (e) {
                          setD(() {
                            busy = false;
                            err = mapError(e);
                          });
                        }
                      },
                child: Text(tr('save')),
              ),
            ],
          ),
        ),
      ),
    );
    if (created == true) {
      _toast(tr('user_created'));
      _reload();
    }
  }

  Future<void> _resetPin(Map<String, dynamic> u) async {
    final pin = TextEditingController();
    String? err;
    bool busy = false;
    final done = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Directionality(
          textDirection: Lang.i.dir,
          child: AlertDialog(
            title: Text('${tr('reset_pin')}: ${u['name']}'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: pin,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    maxLength: 8,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: tr('new_pin_label'),
                      counterText: '',
                    ),
                  ),
                  if (err != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(err!, style: const TextStyle(color: badRed)),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx, false),
                child: Text(tr('cancel')),
              ),
              FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        if (!RegExp(r'^[0-9]{4,8}$').hasMatch(pin.text)) {
                          setD(() => err = tr('err_pin_format'));
                          return;
                        }
                        setD(() {
                          busy = true;
                          err = null;
                        });
                        try {
                          await Api.i.resetUserPin(u['id'] as int, pin.text);
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } catch (e) {
                          setD(() {
                            busy = false;
                            err = mapError(e);
                          });
                        }
                      },
                child: Text(tr('save')),
              ),
            ],
          ),
        ),
      ),
    );
    if (done == true) {
      _toast(tr('pin_changed'));
      _reload();
    }
  }

  Future<void> _setActive(Map<String, dynamic> u, bool v) async {
    try {
      await Api.i.setUserActive(u['id'] as int, v);
      _reload();
    } catch (e) {
      _toast(mapError(e));
    }
  }

  Future<void> _editUser(Map<String, dynamic> u) async {
    final name = TextEditingController(text: '${u['name']}');
    String role = '${u['role']}';
    String? err;
    bool busy = false;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Directionality(
          textDirection: Lang.i.dir,
          child: AlertDialog(
            title: Text(tr('edit_user')),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: name,
                    decoration: InputDecoration(labelText: tr('name_label')),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: role,
                    decoration: InputDecoration(labelText: tr('role')),
                    items: [
                      DropdownMenuItem(
                        value: 'checker',
                        child: Text(tr('role_checker')),
                      ),
                      DropdownMenuItem(
                        value: 'admin',
                        child: Text(tr('role_admin')),
                      ),
                    ],
                    onChanged: (v) => setD(() => role = v ?? 'checker'),
                  ),
                  if (err != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(err!, style: const TextStyle(color: badRed)),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx, false),
                child: Text(tr('cancel')),
              ),
              FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        if (name.text.trim().isEmpty) {
                          setD(() => err = tr('err_name'));
                          return;
                        }
                        setD(() {
                          busy = true;
                          err = null;
                        });
                        try {
                          await Api.i.updateUser(
                            u['id'] as int,
                            name.text.trim(),
                            role,
                          );
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } catch (e) {
                          setD(() {
                            busy = false;
                            err = mapError(e);
                          });
                        }
                      },
                child: Text(tr('save')),
              ),
            ],
          ),
        ),
      ),
    );
    if (saved == true) {
      _toast(tr('saved'));
      _reload();
    }
  }

  Future<void> _deleteUser(Map<String, dynamic> u) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: Lang.i.dir,
        child: AlertDialog(
          title: Text(tr('remove_user')),
          content: Text(tr('deactivate_user_confirm', {'name': u['name']})),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('remove_user')),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    try {
      await Api.i.deleteUser(u['id'] as int);
      _reload();
      _toast(tr('user_removed'));
    } catch (e) {
      _toast(mapError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppNavigationFrame(
      selected: AppDestination.users,
      child: ListenableBuilder(
        listenable: Lang.i,
        builder: (context, _) => Scaffold(
          appBar: AppBar(
            title: Text(tr('users_title')),
            actions: [
              const LangButton(),
              IconButton(
                tooltip: tr('refresh'),
                onPressed: _reload,
                icon: const AppIcon(AppIcons.refresh),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _addUser,
            icon: const AppIcon(AppIcons.userPlus),
            label: Text(tr('add_user')),
          ),
          body: FutureBuilder<List<Map<String, dynamic>>>(
            future: _f,
            builder: (c, s) {
              if (s.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (s.hasError) return Center(child: Text(mapError(s.error!)));
              final us = s.data!;
              if (us.isEmpty) return Center(child: Text(tr('no_users')));
              return ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                itemCount: us.length,
                itemBuilder: (c, i) {
                  final u = us[i];
                  final active = u['active'] == true;
                  return GlassCard(
                    child: ListTile(
                      title: Text(
                        '${u['name']}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        '${tr(u['role'] == 'admin' ? 'role_admin' : 'role_checker')}  •  ${tr(active ? 'active' : 'inactive')}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Switch(
                            value: active,
                            onChanged: (v) => _setActive(u, v),
                          ),
                          PopupMenuButton<String>(
                            tooltip: tr('users'),
                            onSelected: (action) {
                              if (action == 'pin') _resetPin(u);
                              if (action == 'edit') _editUser(u);
                              if (action == 'remove') _deleteUser(u);
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                value: 'pin',
                                child: Text(tr('reset_pin')),
                              ),
                              PopupMenuItem(
                                value: 'edit',
                                child: Text(tr('edit_user')),
                              ),
                              PopupMenuItem(
                                value: 'remove',
                                child: Text(tr('remove_user')),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}
