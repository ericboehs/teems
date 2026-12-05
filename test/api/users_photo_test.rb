# frozen_string_literal: true

require 'test_helper'

# Tests for Users#photo: me vs. a specific user, the sized-endpoint fallback, and no-photo
class UsersPhotoTest < Minitest::Test
  def setup
    @api_client = Teems::TestHelpers::MockApiClient.new
    @users_api = Teems::Api::Users.new(@api_client, mock_account)
  end

  def test_me_fetches_sized_photo
    @api_client.stub_binary('/v1.0/me/photos/48x48/$value', { body: 'jpgbytes', content_type: 'image/jpeg' })

    photo = @users_api.photo('me')

    assert_equal({ bytes: 'jpgbytes', content_type: 'image/jpeg' }, photo)
  end

  def test_me_falls_back_to_unsized_photo_when_sized_is_not_found
    @api_client.stub_binary('/v1.0/me/photo/$value', { body: 'pngbytes', content_type: 'image/png' })

    photo = @users_api.photo('me')

    assert_equal({ bytes: 'pngbytes', content_type: 'image/png' }, photo)
  end

  def test_me_returns_nil_when_no_photo_anywhere
    assert_nil @users_api.photo('me')
  end

  def test_user_id_fetches_sized_photo
    @api_client.stub_binary('/v1.0/users/user-uuid-123/photos/48x48/$value',
                            { body: 'jpgbytes', content_type: 'image/jpeg' })

    photo = @users_api.photo('user-uuid-123')

    assert_equal({ bytes: 'jpgbytes', content_type: 'image/jpeg' }, photo)
  end

  def test_user_id_falls_back_to_unsized_photo
    @api_client.stub_binary('/v1.0/users/user-uuid-123/photo/$value',
                            { body: 'webpbytes', content_type: 'image/webp' })

    photo = @users_api.photo('user-uuid-123')

    assert_equal({ bytes: 'webpbytes', content_type: 'image/webp' }, photo)
  end

  def test_user_id_returns_nil_when_no_photo
    assert_nil @users_api.photo('user-uuid-123')
  end

  def test_user_id_encodes_user_id_in_path
    @api_client.stub_binary('photos/48x48', { body: 'x', content_type: 'image/png' })
    @users_api.photo('user+id=')
    call = @api_client.calls.first

    assert_includes call[:path], URI.encode_www_form_component('user+id=')
  end

  def test_custom_size_is_used_in_path
    @api_client.stub_binary('/v1.0/me/photos/96x96/$value', { body: 'x', content_type: 'image/png' })
    @users_api.photo('me', size: '96x96')
    call = @api_client.calls.first

    assert_includes call[:path], '/v1.0/me/photos/96x96/$value'
  end

  def test_me_raises_on_auth_error
    @api_client.stub_error('/v1.0/me/photos', Teems::AuthError.new('expired'))

    assert_raises(Teems::AuthError) { @users_api.photo('me') }
  end
end
