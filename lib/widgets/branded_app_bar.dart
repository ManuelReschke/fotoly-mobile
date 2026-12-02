import 'package:flutter/material.dart';

import 'pixelfox_logo.dart';

class BrandedAppBar extends StatelessWidget implements PreferredSizeWidget {
  const BrandedAppBar({
    super.key,
    required this.title,
    this.actions,
    this.showLogo = true,
  });

  final String title;
  final List<Widget>? actions;
  final bool showLogo;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final showBackButton =
        ModalRoute.of(context)?.impliesAppBarDismissal ?? false;

    return AppBar(
      centerTitle: true,
      leadingWidth: showLogo && showBackButton ? 96 : 56,
      leading: showLogo
          ? Padding(
              padding: const EdgeInsetsDirectional.only(start: 16),
              child: Row(
                children: [
                  const PixelfoxLogo(size: 28, mark: true),
                  if (showBackButton) ...[
                    const SizedBox(width: 4),
                    const BackButton(),
                  ],
                ],
              ),
            )
          : null,
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 18,
          letterSpacing: 0.2,
        ),
      ),
      actions: actions,
    );
  }
}
