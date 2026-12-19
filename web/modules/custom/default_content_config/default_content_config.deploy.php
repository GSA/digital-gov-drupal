<?php

/**
 * @file
 * Deploy hooks for the Default Content Config module.
 */

use Drupal\Core\File\FileExists;
use Drupal\Core\File\FileSystemInterface;

/**
 * Sets the GSA seal as the footer identifier logo.
 *
 * Default content only applies to fresh installs, so existing sites need the
 * seal pushed onto the Identifier config page.
 */
function default_content_config_deploy_gsa_seal_identifier_logo(): string {
  $entity_type_manager = \Drupal::entityTypeManager();

  /** @var \Drupal\config_pages\ConfigPagesInterface|null $identifier */
  $identifier = $entity_type_manager->getStorage('config_pages')->load('identifier');
  if (!$identifier) {
    return 'No Identifier config page exists; nothing to update.';
  }

  $source = \Drupal::service('extension.list.module')->getPath('default_content_config') . '/content/file/gsa.png';
  $seal = file_get_contents($source);
  if ($seal === FALSE) {
    throw new \RuntimeException("Could not read the GSA seal from $source.");
  }

  // A site installed from default content already has the seal.
  $current_file = $identifier->get('field_logo_icon')->entity?->get('field_media_image')->entity;
  if ($current_file && @file_get_contents($current_file->getFileUri()) === $seal) {
    return 'The Identifier logo is already the GSA seal.';
  }

  // Match the media image field's YYYY-MM upload directory.
  $directory = 'public://' . date('Y-m', \Drupal::time()->getRequestTime());
  \Drupal::service('file_system')->prepareDirectory($directory, FileSystemInterface::CREATE_DIRECTORY | FileSystemInterface::MODIFY_PERMISSIONS);
  $file = \Drupal::service('file.repository')->writeData($seal, "$directory/gsa-seal-white.png", FileExists::Rename);

  $media = $entity_type_manager->getStorage('media')->create([
    'bundle' => 'image',
    'name' => 'GSA seal (white)',
    'uid' => 1,
    'status' => TRUE,
    'field_media_image' => [
      'target_id' => $file->id(),
      'alt' => 'GSA seal',
    ],
  ]);
  $media->save();

  $identifier->set('field_logo_icon', $media->id());
  $identifier->save();

  return sprintf('Set the Identifier logo to the GSA seal (media %d, %s).', $media->id(), $file->getFileUri());
}
