import { BackupExtensionAbility, BundleVersion } from '@kit.CoreFileKit';
import { Logger } from '../common/Logger';

export default class EntryBackupAbility extends BackupExtensionAbility {
  async onBackup(): Promise<void> {
    Logger.info('EntryBackupAbility', 'onBackup invoked');
    await Promise.resolve();
  }

  async onRestore(bundleVersion: BundleVersion): Promise<void> {
    Logger.info('EntryBackupAbility', `onRestore invoked: ${JSON.stringify(bundleVersion)}`);
    await Promise.resolve();
  }
}
