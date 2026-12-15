// GENERATED CODE - DO NOT MODIFY BY HAND

// ignore_for_file: implicit_dynamic_parameter, require_trailing_commas, cast_nullable_to_non_nullable, lines_longer_than_80_chars, strict_raw_type, unnecessary_lambdas

part of 'shorebird_yaml.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ShorebirdYaml _$ShorebirdYamlFromJson(Map json) => $checkedCreate(
  'ShorebirdYaml',
  json,
  ($checkedConvert) {
    $checkKeys(
      json,
      allowedKeys: const [
        'app_id',
        'flavors',
        'base_url',
        'auto_update',
        'patch_verification',
        'channel',
        'keep_sdk_collection_methods',
        'keep_flutter_widgets',
        'crash_reporting',
        'flutter_version',
      ],
    );
    final val = ShorebirdYaml(
      appId: $checkedConvert('app_id', (v) => v as String),
      flavors: $checkedConvert(
        'flavors',
        (v) => (v as Map?)?.map((k, e) => MapEntry(k as String, e as String)),
      ),
      baseUrl: $checkedConvert('base_url', (v) => v as String?),
      autoUpdate: $checkedConvert('auto_update', (v) => v as bool?),
      patchVerification: $checkedConvert(
        'patch_verification',
        (v) => $enumDecodeNullable(_$PatchVerificationEnumMap, v),
      ),
      channel: $checkedConvert('channel', (v) => v as String?),
      keepSdkCollectionMethods: $checkedConvert(
        'keep_sdk_collection_methods',
        (v) => v as bool?,
      ),
      keepFlutterWidgets: $checkedConvert(
        'keep_flutter_widgets',
        (v) => v as bool?,
      ),
      crashReporting: $checkedConvert('crash_reporting', (v) => v as bool?),
      flutterVersionValue: $checkedConvert('flutter_version', (v) => v),
    );
    return val;
  },
  fieldKeyMap: const {
    'appId': 'app_id',
    'baseUrl': 'base_url',
    'autoUpdate': 'auto_update',
    'patchVerification': 'patch_verification',
    'keepSdkCollectionMethods': 'keep_sdk_collection_methods',
    'keepFlutterWidgets': 'keep_flutter_widgets',
    'crashReporting': 'crash_reporting',
    'flutterVersionValue': 'flutter_version',
  },
);

Map<String, dynamic> _$ShorebirdYamlToJson(
  ShorebirdYaml instance,
) => <String, dynamic>{
  'app_id': instance.appId,
  'flavors': instance.flavors,
  'base_url': instance.baseUrl,
  'auto_update': instance.autoUpdate,
  'patch_verification': _$PatchVerificationEnumMap[instance.patchVerification],
  'channel': instance.channel,
  'keep_sdk_collection_methods': instance.keepSdkCollectionMethods,
  'keep_flutter_widgets': instance.keepFlutterWidgets,
  'crash_reporting': instance.crashReporting,
};

const _$PatchVerificationEnumMap = {
  PatchVerification.strict: 'strict',
  PatchVerification.installOnly: 'install_only',
};
