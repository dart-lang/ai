// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../agent/agent.dart';
import '../agent/adapters/agent_skills_adapter.dart';
import '../agent/agent_adapter.dart';
import '../agent/agent_adapter_factory.dart';
import '../models/global_config.dart';
import '../models/skill_manifest.dart';
import 'dialog_support.dart';
import 'skill_scanner.dart';

/// Result of installing skills for an agent.
class SkillInstallResult {
  /// The updated manifest after installation.
  final SkillManifest manifest;

  /// The updated global config after installation.
  final GlobalConfig globalConfig;

  /// Info for each installed skill (for logging).
  final List<InstalledSkillInfo> installed;

  const SkillInstallResult({
    required this.manifest,
    required this.globalConfig,
    required this.installed,
  });
}

/// Info about a single installed skill.
class InstalledSkillInfo {
  final String agentName;
  final String skillName;
  final String sourceUri;
  final bool isGlobal;

  const InstalledSkillInfo({
    required this.agentName,
    required this.skillName,
    required this.sourceUri,
    this.isGlobal = false,
  });
}

/// Result of removing skills for an agent.
class SkillRemoveResult {
  /// The updated manifest after removal.
  final SkillManifest manifest;

  /// Number of skills removed.
  final int removedCount;

  /// Info for each removed skill (for logging).
  final List<RemovedSkillInfo> removed;

  const SkillRemoveResult({
    required this.manifest,
    required this.removedCount,
    required this.removed,
  });
}

/// Info about a single removed skill.
class RemovedSkillInfo {
  final String agentName;
  final String skillName;

  const RemovedSkillInfo({required this.agentName, required this.skillName});
}

class _PackageInstallResult {
  final SkillManifest manifest;
  final GlobalConfig globalConfig;
  final List<InstalledSkillEntry> updatedSkillEntries;
  final List<InstalledSkillInfo> installedInfos;

  _PackageInstallResult({
    required this.manifest,
    required this.globalConfig,
    required this.updatedSkillEntries,
    required this.installedInfos,
  });
}

/// Service for installing and removing skills across agents.
class SkillInstaller {
  final DialogSupport? _dialogSupport;

  SkillInstaller(this._dialogSupport);

  static final logger = Logger('SkillInstaller');

  /// Installs [skills] for the given [agent] at [rootPath], returning
  /// an updated version of [previousManifest].
  ///
  /// Removes existing skills for each package before reinstalling.
  ///
  /// If [selectedSkills] is provided, only skills with these names will be
  /// modified. This includes deleting of existing skills.
  ///
  /// Sources in [missingSourceUris] could not be scanned this time (a linked
  /// directory that is not available), so their installed skills are kept.
  ///
  /// Skills in [heldSkills] are left as they are: not installed, not removed,
  /// and without a new manifest entry.
  Future<SkillInstallResult?> installSkillsForAgent({
    required Agent agent,
    required String rootPath,
    required List<ScannedSkill> skills,
    required SkillManifest previousManifest,
    required GlobalConfig globalConfig,
    Set<String>? selectedSkills,
    Set<String> sourceUris = const {},
    Set<String> missingSourceUris = const {},
    Set<ScannedSkill> heldSkills = const {},
  }) async {
    final adapter = createAgentAdapter(agent, rootPath, _dialogSupport);
    if (adapter is AgentSkillsAdapter) {
      if (!await adapter.performMigrations(previousManifest)) {
        return null;
      }
    }
    await adapter.ensureSkillsDirectory();

    final skillsBySource = _groupSkillsBySource(skills);

    var updatedManifest = previousManifest;
    final installedSkillInfos = <InstalledSkillInfo>[];

    for (final entry in skillsBySource.entries) {
      final sourceUri = entry.key;
      final sourceSkills = entry.value.values;

      final existingPkgs = updatedManifest.sourceUrisForAgent(agent.cliName);
      final existingEntry = existingPkgs[sourceUri];
      final heldSourceSkills = {
        for (final skill in heldSkills)
          if (skill.sourceUri == sourceUri) skill.skillName,
      };

      final sharedSkills = _skillsInstalledByOtherSources(
        manifest: updatedManifest,
        agent: agent,
        sourceUri: sourceUri,
      );

      final skippedSkills = await _uninstallExistingSkills(
        existingEntry: existingEntry,
        selectedSkills: selectedSkills,
        heldSkills: heldSourceSkills,
        adapter: adapter,
        sharedSkills: sharedSkills,
      );

      final result = await _installSkills(
        skills: sourceSkills,
        skippedSkills: skippedSkills,
        selectedSkills: selectedSkills,
        heldSkills: heldSourceSkills,
        existingEntry: existingEntry,
        agent: agent,
        rootPath: rootPath,
        adapter: adapter,
        globalConfig: globalConfig,
        manifest: updatedManifest,
      );

      updatedManifest = result.manifest;
      globalConfig = result.globalConfig;
      installedSkillInfos.addAll(result.installedInfos);

      _logOrphanedSkills(skippedSkills, adapter, rootPath);

      // A new source whose skills are all held gets no entry.
      if (existingEntry != null || result.updatedSkillEntries.isNotEmpty) {
        updatedManifest = updatedManifest.withSourceUri(
          agent.cliName,
          sourceUri,
          SkillsEntry(skills: result.updatedSkillEntries),
        );
      }
    }

    updatedManifest = await _cleanupMissingPackages(
      agent: agent,
      rootPath: rootPath,
      skillsBySource: skillsBySource,
      manifest: updatedManifest,
      selectedSkills: selectedSkills,
      adapter: adapter,
      sourceUris: sourceUris,
      missingSourceUris: missingSourceUris,
    );

    return SkillInstallResult(
      manifest: updatedManifest,
      globalConfig: globalConfig,
      installed: installedSkillInfos,
    );
  }

  /// Converts [skills] to a nested map, keyed by source URI and then skill
  /// name.
  Map<String, Map<String, ScannedSkill>> _groupSkillsBySource(
    List<ScannedSkill> skills,
  ) {
    final skillsBySource = <String, Map<String, ScannedSkill>>{};
    for (final skill in skills) {
      skillsBySource.putIfAbsent(skill.sourceUri, () => {})[skill.skillName] ??=
          skill;
    }
    return skillsBySource;
  }

  Set<String> _skillsInstalledByOtherSources({
    required SkillManifest manifest,
    required Agent agent,
    required String sourceUri,
  }) => {
    for (final MapEntry(key: otherSourceUri, value: entry)
        in manifest.sourceUrisForAgent(agent.cliName).entries)
      if (otherSourceUri != sourceUri)
        for (final skill in entry.skills)
          if (skill.isInstalled) skill.name,
  };

  /// Uninstalls the [selectedSkills] (or all if not given) in [existingEntry].
  ///
  /// Skills in [sharedSkills] are dropped without deleting their directory,
  /// because another source has a skill with the same name installed there.
  ///
  /// Returns a list of skills in [existingEntry] that were not uninstalled,
  /// either because it failed, they were not in [selectedSkills] or they are
  /// held.
  Future<Set<String>> _uninstallExistingSkills({
    required SkillsEntry? existingEntry,
    required Set<String>? selectedSkills,
    required Set<String> heldSkills,
    required AgentAdapter adapter,
    required Set<String> sharedSkills,
  }) async {
    final skippedSkills = <String>{};
    if (existingEntry != null) {
      for (final existing in existingEntry.skills) {
        if (heldSkills.contains(existing.name) ||
            (selectedSkills != null &&
                !selectedSkills.contains(existing.name))) {
          skippedSkills.add(existing.name);
        } else if (existing.isInstalled &&
            !sharedSkills.contains(existing.name) &&
            !await adapter.removeSkill(existing.name)) {
          skippedSkills.add(existing.name);
        }
      }
    }
    return skippedSkills;
  }

  /// Logs any remaining [skippedSkills] as orphaned skills.
  void _logOrphanedSkills(
    Set<String> skippedSkills,
    AgentAdapter adapter,
    String rootPath,
  ) {
    if (skippedSkills.isNotEmpty) {
      final buffer = StringBuffer(
        'The following skills were not uninstalled but were deleted '
        'upstream and are now orphaned:\n\n',
      );
      for (final skill in skippedSkills) {
        buffer.writeln(
          '- $skill (installed at ${p.relative(p.join(adapter.skillsDirectory, skill), from: rootPath)})',
        );
      }
      logger.warning(buffer.toString());
    }
  }

  /// Installs [skills], filtered by only the [selectedSkills] if provided.
  ///
  /// If any skill appears in [skippedSkills], those also will not be installed,
  /// because it means they were not properly uninstalled. The [skippedSkills]
  /// set is also modified to remove any skill that is matched.
  ///
  /// The [existingEntry] represents the previous manifest entry for the
  /// package, and any [skippedSkills] entries will just be copied to the new
  /// [_PackageInstallResult.updatedSkillEntries].
  ///
  /// A modified local [manifest] and [globalConfig] are returned as a part of
  /// the [_PackageInstallResult].
  Future<_PackageInstallResult> _installSkills({
    required Iterable<ScannedSkill> skills,
    required Set<String> skippedSkills,
    required Set<String>? selectedSkills,
    required Set<String> heldSkills,
    required SkillsEntry? existingEntry,
    required Agent agent,
    required String rootPath,
    required AgentAdapter adapter,
    required GlobalConfig globalConfig,
    required SkillManifest manifest,
  }) async {
    final updatedSkillEntries = <InstalledSkillEntry>[];
    final installedInfos = <InstalledSkillInfo>[];
    var updatedGlobalConfig = globalConfig;
    var updatedManifest = manifest;

    for (final skill in skills) {
      // We skipped uninstalling this skill, just copy its old install entry.
      if (skippedSkills.remove(skill.skillName)) {
        final existing = existingEntry!.skills.firstWhere(
          (s) => s.name == skill.skillName,
        );
        updatedSkillEntries.add(existing);
        continue;
      }

      if (heldSkills.contains(skill.skillName)) continue;

      // New skill, but not in the selected skills to install.
      if (selectedSkills != null && !selectedSkills.contains(skill.skillName)) {
        updatedSkillEntries.add(
          InstalledSkillEntry(
            name: skill.skillName,
            installedAt: DateTime.now().toUtc(),
            contentHash: null,
            isInstalled: false,
            path: skill.path,
          ),
        );
        continue;
      }

      // Actually install the new skill
      final InstallSkillResult installResult;
      try {
        installResult = await adapter.installSkill(skill);
      } on FileSystemException catch (error) {
        if (!skill.isLinked) rethrow;
        // Creating a symlink can fail on Windows without Developer Mode or an
        // elevated shell, which should not abort the other skills.
        logger.severe(
          'Failed to link ${skill.skillName}: $error\n'
          'On Windows, creating symlinks requires Developer Mode or an '
          'elevated shell.',
        );
        continue;
      }
      final installedName = installResult.name;
      updatedSkillEntries.add(
        InstalledSkillEntry(
          name: installedName,
          installedAt: DateTime.now().toUtc(),
          contentHash: installResult.contentHash,
          path: skill.path,
        ),
      );

      // This skill was actually installed fresh, so we record it in the
      // response.
      installedInfos.add(
        InstalledSkillInfo(
          agentName: agent.cliName,
          skillName: skill.skillName,
          sourceUri: skill.sourceUri,
          isGlobal: skill.isGlobal,
        ),
      );

      // update local/global manifests for gitRepos so that we have a back
      // link from each gitRepo to where its skills were installed, for
      // cleanup later on.
      if (skill.gitUrl case var gitUrl?) {
        final installLocation = p.join(
          rootPath,
          agent.skillsRelativePath,
          installedName,
        );

        if (skill.isGlobal) {
          final index = updatedGlobalConfig.gitRepos.indexWhere(
            (r) => r.cloneUrl == gitUrl,
          );
          if (index >= 0) {
            final repo = updatedGlobalConfig.gitRepos[index];
            updatedGlobalConfig = GlobalConfig(
              gitRepos: [
                ...updatedGlobalConfig.gitRepos.sublist(0, index),
                repo.withInstall(installLocation),
                ...updatedGlobalConfig.gitRepos.sublist(index + 1),
              ],
            );
          }
        }
      }
    }

    return _PackageInstallResult(
      manifest: updatedManifest,
      globalConfig: updatedGlobalConfig,
      updatedSkillEntries: updatedSkillEntries,
      installedInfos: installedInfos,
    );
  }

  /// Cleans up any packages that were in the manifest but no longer exist
  /// in the skills list at all.
  ///
  /// If [packageNames] is not empty, then we will only consider the given
  /// packages for cleanup. Sources in [missingSourceUris] are never cleaned
  /// up, since they were not scanned.
  Future<SkillManifest> _cleanupMissingPackages({
    required Agent agent,
    required String rootPath,
    required Map<String, Map<String, ScannedSkill>> skillsBySource,
    required SkillManifest manifest,
    required Set<String>? selectedSkills,
    required AgentAdapter adapter,
    required Set<String> sourceUris,
    required Set<String> missingSourceUris,
  }) async {
    var updatedManifest = manifest;
    final allPkgs = updatedManifest
        .sourceUrisForAgent(agent.cliName)
        .keys
        .toSet();
    final missingPkgs = allPkgs.difference(skillsBySource.keys.toSet());

    for (final pkgName in missingPkgs) {
      if (sourceUris.isNotEmpty && !sourceUris.contains(pkgName)) {
        continue;
      }
      if (missingSourceUris.contains(pkgName)) continue;

      final existingEntry = updatedManifest.sourceUrisForAgent(
        agent.cliName,
      )[pkgName]!;
      final skippedSkills = <String>{};
      final sharedSkills = _skillsInstalledByOtherSources(
        manifest: updatedManifest,
        agent: agent,
        sourceUri: pkgName,
      );

      for (final existing in existingEntry.skills) {
        if (!existing.isInstalled) continue;
        if (selectedSkills != null && !selectedSkills.contains(existing.name)) {
          skippedSkills.add(existing.name);
        } else if (!sharedSkills.contains(existing.name)) {
          if (!await adapter.removeSkill(existing.name)) {
            skippedSkills.add(existing.name);
          }
        }
      }

      if (skippedSkills.isNotEmpty) {
        _logOrphanedSkills(skippedSkills, adapter, rootPath);
        final keptSkills = existingEntry.skills
            .where((s) => skippedSkills.contains(s.name))
            .toList();
        updatedManifest = updatedManifest.withSourceUri(
          agent.cliName,
          pkgName,
          SkillsEntry(skills: keptSkills),
        );
      } else {
        updatedManifest = updatedManifest.withoutSourceUri(
          agent.cliName,
          pkgName,
        );
      }
    }
    return updatedManifest;
  }

  /// Removes skills for [agent] from [manifest].
  ///
  /// If [sourceUris] is not empty, only those sources skills are removed.
  /// If [skillNames] is not empty, only those specific skills are removed.
  ///
  /// A skill's directory is deleted only if its source has the skill installed
  /// and no other source has a skill with the same name installed there.
  Future<SkillRemoveResult> removeSkillsForAgent({
    required Agent agent,
    required String rootPath,
    required SkillManifest manifest,
    Set<String> sourceUris = const {},
    Set<String> skillNames = const {},
  }) async {
    final adapter = createAgentAdapter(agent, rootPath, _dialogSupport);
    final removed = <RemovedSkillInfo>[];

    final sourceUriInstalls = manifest.sourceUrisForAgent(agent.cliName);

    for (final MapEntry(key: sourceUri, value: SkillsEntry(skills: skills))
        in sourceUriInstalls.entries) {
      if (sourceUris.isNotEmpty && !sourceUris.contains(sourceUri)) {
        continue;
      }

      // Read from the manifest as updated so far: once the other sources of a
      // skill are removed, the last one deletes its directory.
      final sharedSkills = _skillsInstalledByOtherSources(
        manifest: manifest,
        agent: agent,
        sourceUri: sourceUri,
      );
      bool ownsDirectory(InstalledSkillEntry skill) =>
          skill.isInstalled && !sharedSkills.contains(skill.name);

      if (skillNames.isEmpty) {
        manifest = manifest.withoutSourceUri(agent.cliName, sourceUri);
        for (final skill in skills.where(ownsDirectory)) {
          await adapter.removeSkill(skill.name);
          removed.add(
            RemovedSkillInfo(agentName: agent.cliName, skillName: skill.name),
          );
        }
      } else {
        final skillsToRemove = skills
            .where((s) => skillNames.contains(s.name))
            .toList();
        final skillsToKeep = skills
            .where((s) => !skillNames.contains(s.name))
            .toList();

        if (skillsToRemove.isNotEmpty) {
          for (final skill in skillsToRemove.where(ownsDirectory)) {
            await adapter.removeSkill(skill.name);
            removed.add(
              RemovedSkillInfo(agentName: agent.cliName, skillName: skill.name),
            );
          }

          if (skillsToKeep.isEmpty) {
            manifest = manifest.withoutSourceUri(agent.cliName, sourceUri);
          } else {
            manifest = manifest.withSourceUri(
              agent.cliName,
              sourceUri,
              SkillsEntry(skills: skillsToKeep),
            );
          }
        }
      }
    }
    return SkillRemoveResult(
      manifest: manifest,
      removedCount: removed.length,
      removed: removed,
    );
  }

  /// Removes all skills for all agents in [manifest].
  /// Returns the updated (empty) manifest.
  Future<SkillManifest> removeAllSkills({
    required String rootPath,
    required SkillManifest manifest,
  }) async {
    var updated = manifest;
    for (final agentName in manifest.allAgents.toList()) {
      final agent = Agent.fromCliName(agentName);
      if (agent == null) continue;
      final result = await removeSkillsForAgent(
        agent: agent,
        rootPath: rootPath,
        manifest: updated,
      );
      updated = result.manifest;
    }
    return updated;
  }
}
