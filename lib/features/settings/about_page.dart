import 'package:material_ui/material_ui.dart';

import '../../core/app_version.dart';
import '../../core/ui/app_ui.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('关于 NewClass')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  color: scheme.primaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
                    child: Column(
                      children: [
                        IconBadge(
                          icon: Icons.pets_rounded,
                          size: 72,
                          radius: 24,
                          color: scheme.primary,
                          background: scheme.surfaceContainerLowest,
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'NewClass',
                          style: theme.textTheme.headlineMedium?.copyWith(
                            color: scheme.onPrimaryContainer,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '校园课表与生活助手',
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                        const SizedBox(height: 14),
                        FutureBuilder<String>(
                          future: AppVersion.label(),
                          builder: (context, snapshot) => Text(
                            snapshot.data ?? 'newclass',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: scheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                const SectionLabel(text: '开发者'),
                const SizedBox(height: 10),
                Card(
                  margin: EdgeInsets.zero,
                  child: Column(
                    children: [
                      _AboutRow(
                        icon: Icons.person_outline_rounded,
                        label: '作者',
                        value: 'adnogpu',
                      ),
                      const Divider(indent: 66, endIndent: 16),
                      _AboutRow(
                        icon: Icons.school_outlined,
                        label: '面向学校',
                        value: '福建师范大学协和学院',
                      ),
                      const Divider(indent: 66, endIndent: 16),
                      const _AboutRow(
                        icon: Icons.code_rounded,
                        label: '项目性质',
                        value: '学生独立开发 · 第三方应用',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 17),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('关于这个应用', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 8),
                        Text(
                          'NewClass 用于查看课表、上下课倒计时、宿舍电费和校园生活信息。应用免费、开源、无广告。',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.55,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Center(
                  child: Text(
                    '感谢每一位使用和反馈 NewClass 的同学',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AboutRow extends StatelessWidget {
  const _AboutRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Row(
        children: [
          IconBadge(
            icon: icon,
            size: 38,
            radius: 12,
            color: scheme.primary,
            background: scheme.primary.withValues(alpha: 0.1),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(label, style: theme.textTheme.titleMedium)),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
