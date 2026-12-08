import 'dart:io';
import 'dart:ui' as ui;

import 'package:dbus/dbus.dart';
import 'package:flutter/services.dart';

/// Tray icon on Linux as a StatusNotifierItem with a com.canonical.dbusmenu menu, spoken over
/// D-Bus directly so the app needs no native tray library. KDE shows these natively; GNOME needs
/// the AppIndicator extension, which the setup wizard checks for.
class LinuxTray {
  LinuxTray({required this.onShow, required this.onQuit});

  final Future<void> Function() onShow;
  final Future<void> Function() onQuit;

  static const watcherName = 'org.kde.StatusNotifierWatcher';

  final _client = DBusClient.session();
  bool registered = false;

  /// Whether a tray host is running in this session.
  static Future<bool> available() async {
    final client = DBusClient.session();
    try {
      return await client.getNameOwner(watcherName) != null;
    } on Object {
      return false;
    } finally {
      await client.close();
    }
  }

  Future<void> start() async {
    try {
      final name = 'org.kde.StatusNotifierItem-$pid-1';
      await _client.requestName(name);
      await _client.registerObject(_Item(this, await _iconPixmap()));
      await _client.registerObject(_Menu(this));
      await _client.callMethod(
        destination: watcherName,
        path: DBusObjectPath('/StatusNotifierWatcher'),
        interface: watcherName,
        name: 'RegisterStatusNotifierItem',
        values: [DBusString(name)],
      );
      registered = true;
    } on Object {
      registered = false; // no tray host
    }
  }

  Future<void> close() => _client.close();

  /// The app icon as ARGB32 in network byte order, as the specification asks.
  static Future<DBusValue> _iconPixmap() async {
    const size = 64;
    final data = await rootBundle.load('assets/icon.png');
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(), targetWidth: size, targetHeight: size);
    final image = (await codec.getNextFrame()).image;
    final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!.buffer.asUint8List();
    final argb = Uint8List(rgba.length);
    for (var i = 0; i < rgba.length; i += 4) {
      argb[i] = rgba[i + 3];
      argb[i + 1] = rgba[i];
      argb[i + 2] = rgba[i + 1];
      argb[i + 3] = rgba[i + 2];
    }
    return DBusArray(DBusSignature('(iiay)'), [
      DBusStruct([const DBusInt32(size), const DBusInt32(size), DBusArray.byte(argb)]),
    ]);
  }
}

class _Item extends DBusObject {
  _Item(this.tray, this.pixmap) : super(DBusObjectPath('/StatusNotifierItem'));

  final LinuxTray tray;
  final DBusValue pixmap;
  static const _interface = 'org.kde.StatusNotifierItem';

  Map<String, DBusValue> get _properties => {
        'Category': const DBusString('Hardware'),
        'Id': const DBusString('justaboard'),
        'Title': const DBusString('Justaboard'),
        'Status': const DBusString('Active'),
        'IconName': const DBusString(''),
        'IconPixmap': pixmap,
        'ItemIsMenu': const DBusBoolean(false),
        'Menu': DBusObjectPath('/MenuBar'),
        'ToolTip': DBusStruct([
          const DBusString(''),
          DBusArray(DBusSignature('(iiay)')),
          const DBusString('Justaboard'),
          const DBusString(''),
        ]),
      };

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != _interface) return DBusMethodErrorResponse.unknownInterface();
    switch (call.name) {
      case 'Activate':
      case 'SecondaryActivate':
        await tray.onShow();
        return DBusMethodSuccessResponse();
      case 'ContextMenu':
      case 'Scroll':
        return DBusMethodSuccessResponse();
    }
    return DBusMethodErrorResponse.unknownMethod();
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    final v = interface == _interface ? _properties[name] : null;
    return v == null ? DBusMethodErrorResponse.unknownProperty() : DBusGetPropertyResponse(v);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async =>
      DBusGetAllPropertiesResponse(interface == _interface ? _properties : {});
}

/// A two-item menu: 顯示 (1) and 結束 (2).
class _Menu extends DBusObject {
  _Menu(this.tray) : super(DBusObjectPath('/MenuBar'));

  final LinuxTray tray;
  static const _interface = 'com.canonical.dbusmenu';
  static const _items = {1: '顯示', 2: '結束'};

  DBusValue _item(int id, Map<String, DBusValue> props, List<DBusValue> children) => DBusStruct([
        DBusInt32(id),
        DBusDict.stringVariant(props),
        DBusArray.variant(children),
      ]);

  DBusValue get _layout => _item(0, {'children-display': const DBusString('submenu')}, [
        for (final e in _items.entries) _item(e.key, {'label': DBusString(e.value)}, []),
      ]);

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != _interface) return DBusMethodErrorResponse.unknownInterface();
    switch (call.name) {
      case 'GetLayout':
        return DBusMethodSuccessResponse([const DBusUint32(1), _layout]);
      case 'GetGroupProperties':
        return DBusMethodSuccessResponse([
          DBusArray(DBusSignature('(ia{sv})'), [
            for (final e in _items.entries)
              DBusStruct([DBusInt32(e.key), DBusDict.stringVariant({'label': DBusString(e.value)})]),
          ]),
        ]);
      case 'GetProperty':
        return DBusMethodSuccessResponse([const DBusVariant(DBusString(''))]);
      case 'Event':
        final id = call.values[0].asInt32();
        final event = call.values[1].asString();
        if (event == 'clicked') {
          if (id == 1) await tray.onShow();
          if (id == 2) await tray.onQuit();
        }
        return DBusMethodSuccessResponse();
      case 'EventGroup':
        return DBusMethodSuccessResponse([DBusArray.int32([])]);
      case 'AboutToShow':
        return DBusMethodSuccessResponse([const DBusBoolean(false)]);
      case 'AboutToShowGroup':
        return DBusMethodSuccessResponse([DBusArray.int32([]), DBusArray.int32([])]);
    }
    return DBusMethodErrorResponse.unknownMethod();
  }

  Map<String, DBusValue> get _properties => {
        'Version': const DBusUint32(3),
        'TextDirection': const DBusString('ltr'),
        'Status': const DBusString('normal'),
        'IconThemePath': DBusArray.string([]),
      };

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    final v = interface == _interface ? _properties[name] : null;
    return v == null ? DBusMethodErrorResponse.unknownProperty() : DBusGetPropertyResponse(v);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async =>
      DBusGetAllPropertiesResponse(interface == _interface ? _properties : {});
}
