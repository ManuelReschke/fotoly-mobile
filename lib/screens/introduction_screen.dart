import 'package:flutter/material.dart';

import '../l10n/l10n_scope.dart';
import '../widgets/pixelfox_logo.dart';

class IntroductionScreen extends StatefulWidget {
  const IntroductionScreen({super.key, required this.onFinish});

  final VoidCallback onFinish;

  @override
  State<IntroductionScreen> createState() => _IntroductionScreenState();
}

class _IntroductionScreenState extends State<IntroductionScreen> {
  int step = 0;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    final pages = [
      (s.introWelcome, s.introWelcomeBody, const PixelfoxLogo(size: 76)),
      (
        s.introFolders,
        s.introFoldersBody,
        const Icon(Icons.folder_copy_outlined, size: 72),
      ),
      (
        s.introBackup,
        s.introBackupBody,
        const Icon(Icons.cloud_upload_outlined, size: 72),
      ),
    ];
    final (title, body, graphic) = pages[step];
    final last = step == pages.length - 1;
    return Scaffold(
      appBar: AppBar(
        title: Text(s.introTitle),
        leading: step == 0
            ? null
            : BackButton(onPressed: () => setState(() => step--)),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 70,
                    backgroundColor: theme.colorScheme.primaryContainer,
                    foregroundColor: theme.colorScheme.onPrimaryContainer,
                    child: graphic,
                  ),
                  const SizedBox(height: 32),
                  Text(
                    '${step + 1} / ${pages.length}',
                    style: theme.textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    header: true,
                    child: Text(
                      title,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    body,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 32),
                  FilledButton.icon(
                    onPressed: last
                        ? widget.onFinish
                        : () => setState(() => step++),
                    icon: Icon(last ? Icons.check : Icons.arrow_forward),
                    label: Text(last ? s.introFinish : s.introNext),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
