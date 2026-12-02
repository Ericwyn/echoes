import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/constants/app_identity.dart';
import '../../../core/design/echo_design.dart';
import '../../../core/utils/logger.dart';

const _buildSource = String.fromEnvironment(
  'ECHO_BUILD_SOURCE',
  defaultValue: '本地构建',
);
const _buildCommit = String.fromEnvironment('ECHO_BUILD_COMMIT');
const _buildFlutterVersion = String.fromEnvironment('ECHO_FLUTTER_VERSION');

/// Build and application information, hosted by the normal content navigator.
class AboutPage extends StatefulWidget {
  const AboutPage({super.key});

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  late final Future<PackageInfo?> _packageInfo = _loadPackageInfo();

  Future<PackageInfo?> _loadPackageInfo() async {
    try {
      return await PackageInfo.fromPlatform();
    } catch (error) {
      Logger.warnWithTag('ABOUT', 'cannot load package information', error);
      return null;
    }
  }

  String get _platformLabel {
    if (kIsWeb) return 'Web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'Android',
      TargetPlatform.iOS => 'iOS',
      TargetPlatform.linux => 'Linux',
      TargetPlatform.macOS => 'macOS',
      TargetPlatform.windows => 'Windows',
      TargetPlatform.fuchsia => 'Fuchsia',
    };
  }

  Future<void> _copyAboutInfo(String details) async {
    try {
      await Clipboard.setData(ClipboardData(text: details));
      if (!mounted) return;
      showEchoMessage(context, '版本信息已复制', kind: EchoMessageKind.success);
    } catch (error) {
      if (!mounted) return;
      showEchoMessage(context, '复制版本信息失败: $error', kind: EchoMessageKind.error);
    }
  }

  Future<void> _openProjectHome() async {
    try {
      final opened = await launchUrl(
        Uri.parse('https://github.com/Ericwyn/echoes'),
        mode: LaunchMode.externalApplication,
      );
      if (!opened) throw StateError('无法打开浏览器');
    } catch (error) {
      if (!mounted) return;
      showEchoMessage(context, '打开项目主页失败: $error', kind: EchoMessageKind.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    return EchoScaffold(
      topBar: EchoTopBar.back(context: context, title: '关于 $echoBrandName'),
      body: FutureBuilder<PackageInfo?>(
        future: _packageInfo,
        builder: (context, snapshot) => _buildContent(
          context,
          snapshot.data,
          loading: snapshot.connectionState != ConnectionState.done,
        ),
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    PackageInfo? packageInfo, {
    required bool loading,
  }) {
    final version = packageInfo?.version.isNotEmpty == true
        ? packageInfo!.version
        : (loading ? '读取中…' : '暂不可用');
    final buildNumber = packageInfo?.buildNumber.isNotEmpty == true
        ? packageInfo!.buildNumber
        : (loading ? '读取中…' : '暂不可用');
    final packageName = packageInfo?.packageName.trim() ?? '';
    final hasSeparatePackageName =
        packageName.isNotEmpty && packageName != echoApplicationId;
    final platform = _platformLabel;
    final installer = packageInfo?.installerStore;
    final details = <String>[
      '应用: $echoBrandName',
      '版本: $version',
      '构建号: $buildNumber',
      '应用 ID: $echoApplicationId',
      if (hasSeparatePackageName) '包名: $packageName',
      '运行平台: $platform',
      '构建来源: $_buildSource',
      if (_buildFlutterVersion.isNotEmpty) 'Flutter: $_buildFlutterVersion',
      if (_buildCommit.isNotEmpty) 'Git 提交: $_buildCommit',
      if (installer != null && installer.isNotEmpty) '安装来源: $installer',
    ].join('\n');

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          key: const PageStorageKey<String>('echo-about-scroll'),
          padding: EdgeInsets.fromLTRB(
            context.echoSpacing.md,
            context.echoSpacing.sm,
            context.echoSpacing.md,
            context.echoSpacing.xxl + context.echoShellBottomObstruction,
          ),
          children: <Widget>[
            EchoSurface(
              level: EchoSurfaceLevel.raised,
              borderColor: context.echoColors.controlBoundary,
              padding: EdgeInsets.all(context.echoSpacing.md),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SizedBox.square(
                    dimension: context.echoInteraction.minimumTouchTarget,
                    child: Center(
                      child: Icon(
                        AppIcons.musicFilled,
                        size: 28,
                        color: context.echoColors.accent,
                      ),
                    ),
                  ),
                  SizedBox(width: context.echoSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          echoBrandName,
                          style: context.echoTypography.headline,
                        ),
                        SizedBox(height: context.echoSpacing.xxs),
                        Text(
                          '回响 · 基于 Subsonic API 的音乐客户端',
                          style: context.echoTypography.body.copyWith(
                            color: context.echoColors.muted,
                          ),
                        ),
                        SizedBox(height: context.echoSpacing.xxs),
                        Text(
                          '版本 $version · 构建 $buildNumber',
                          style: context.echoTypography.metadata.copyWith(
                            color: context.echoColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: context.echoSpacing.md),
            const EchoSectionHeader(title: '版本与构建'),
            SizedBox(height: context.echoSpacing.xs),
            EchoSurface(
              level: EchoSurfaceLevel.raised,
              borderColor: context.echoColors.controlBoundary,
              padding: EdgeInsets.all(context.echoSpacing.md),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final columns =
                      constraints.maxWidth >= 560 &&
                          MediaQuery.textScalerOf(context).scale(1) <= 1.3
                      ? 2
                      : 1;
                  final gap = context.echoSpacing.lg;
                  final width =
                      (constraints.maxWidth - gap * (columns - 1)) / columns;
                  final entries = <(String, String)>[
                    ('版本号', version),
                    ('构建号', buildNumber),
                    ('应用 ID', echoApplicationId),
                    if (hasSeparatePackageName) ('包名', packageName),
                    ('运行平台', platform),
                    ('构建来源', _buildSource),
                    if (_buildFlutterVersion.isNotEmpty)
                      ('Flutter 版本', _buildFlutterVersion),
                    if (_buildCommit.isNotEmpty) ('Git 提交', _buildCommit),
                    if (installer != null && installer.isNotEmpty)
                      ('安装来源', installer),
                  ];
                  return Wrap(
                    spacing: gap,
                    runSpacing: context.echoSpacing.sm,
                    children: <Widget>[
                      for (final (label, value) in entries)
                        SizedBox(
                          width: width,
                          child: _AboutInfoLine(label: label, value: value),
                        ),
                    ],
                  );
                },
              ),
            ),
            SizedBox(height: context.echoSpacing.md),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: context.echoSpacing.xs,
              runSpacing: context.echoSpacing.xs,
              children: <Widget>[
                EchoButton.ghost(label: '项目主页', onPressed: _openProjectHome),
                EchoButton.secondary(
                  label: '复制版本信息',
                  onPressed: loading ? null : () => _copyAboutInfo(details),
                ),
              ],
            ),
            SizedBox(height: context.echoSpacing.md),
            Text(
              '© 2026 ${echoDisplayName()}',
              style: context.echoTypography.metadata.copyWith(
                color: context.echoColors.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AboutInfoLine extends StatelessWidget {
  const _AboutInfoLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: '$label，$value',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              label,
              style: context.echoTypography.metadata.copyWith(
                color: context.echoColors.muted,
              ),
            ),
            SizedBox(height: context.echoSpacing.xxs),
            SelectableText(value, style: context.echoTypography.body),
          ],
        ),
      ),
    );
  }
}
